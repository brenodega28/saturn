import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
struct FleetPair {
    static let destination = "build-box"

    var local: DaemonHarness
    var remote: DaemonHarness
    let localProject: Project
    let remoteProject: Project
    let originChat: Chat

    static func make(remoteMode: String = "slow") async throws -> FleetPair {
        let local = try await DaemonHarness.make(mode: "normal")
        let remote = try await DaemonHarness.make(mode: remoteMode)
        try await remote.installLegacyWorkflows()
        let localProject = try local.host.database.openProject(at: local.repo.root)
        let remoteProject = try remote.host.database.openProject(at: remote.repo.root)
        let originChat = try local.host.database.ensureMainChat(projectId: localProject.id!)
        let pair = FleetPair(local: local, remote: remote, localProject: localProject, remoteProject: remoteProject, originChat: originChat)
        pair.point(local.host.fleet)
        return pair
    }

    var remoteSocket: URL { remote.paths.daemonSocket }
    var remoteID: DaemonID { remote.host.identity.id }

    func point(_ fleet: FleetBridge) {
        let socket = remoteSocket
        fleet.transport = { _ in .socket(socket) }
        fleet.backoff = [.milliseconds(50)]
    }

    func register() async throws {
        _ = try await local.host.perform(FleetCommands.Register(destination: Self.destination))
        try await waitUntilConnected()
    }

    func waitUntilConnected() async throws {
        try await waitUntil(timeout: .seconds(20)) {
            local.host.fleet.statuses.first?.state == .connected
        }
    }

    func remoteTask(_ title: String) throws -> Chat {
        let task = try remote.host.database.insert(Chat(
            projectId: remoteProject.id!, title: title, body: "Do it on the host.", source: .chat, status: .incoming,
            kind: .task, createdAt: .now, updatedAt: .now
        ))
        try remote.host.database.save(TaskOrigin(taskId: task.id!, daemonId: local.host.identity.id.uuidString, chatId: originChat.id!))
        try local.host.database.insert(RemoteTaskRef(
            destination: Self.destination, daemonId: remoteID.uuidString, remoteTaskId: task.id!, remoteProjectId: remoteProject.id!,
            projectName: remoteProject.name, title: title, originChatId: originChat.id!
        ))
        return task
    }

    func reports() -> [ChatMessage] {
        ((try? local.host.database.chatMessages(taskId: originChat.id!)) ?? []).filter { $0.title?.hasPrefix("task-report:remote:") == true }
    }

    func askQuestion(on task: Chat, database: AppDatabase? = nil) throws {
        _ = try (database ?? remote.host.database).createChatRequest(ChatRequest(
            projectId: task.projectId, taskId: task.id, kind: .question, title: "Pilot asks", body: "Blue or green?", createdAt: .now
        ))
    }

    func spec(_ title: String) -> String {
        SpecDocument(
            title: title, status: .approved, summary: "Add a hello line on the build box.", acceptanceCriteria: [SpecCriterion(text: "hello.txt exists")],
            verification: "cat hello.txt"
        ).markdown
    }

    func cleanUp() async {
        await local.cleanUp()
        await remote.cleanUp()
    }
}

extension DaemonHarness {
    func options(fleetTransport: FleetBridge.Transport? = nil) -> HostOptions {
        var environment = ProcessInfo.processInfo.environment
        environment["FAKE_DIR"] = bin.path
        environment["PATH"] = ToolLocator().searchPath
        return HostOptions(
            claudeExecutable: bin.appending(path: "claude"), launcher: InProcessAgentLauncher(), processEnvironment: environment, stopGracePeriod: .milliseconds(150),
            pollInterval: .milliseconds(20), livePublishInterval: .milliseconds(50), runsBackgroundLoops: false, providerMode: .claudeSignIn,
            fleetTransport: fleetTransport, fleetBackoff: [.milliseconds(50)],
            skipsInitialEnvironmentCheck: true, remoteAccessShutdownGrace: .milliseconds(100)
        )
    }

    func restarted(fleetTransport: FleetBridge.Transport? = nil) async throws -> DaemonHarness {
        await host.stop()
        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: options(fleetTransport: fleetTransport))
        return DaemonHarness(repo: repo, bin: bin, data: data, clientRoot: clientRoot, host: host)
    }
}

@MainActor
@Suite(.serialized) struct FleetTests {
    @Test func registerPersistsAcrossRestartAndReconnectsOnLaunch() async throws {
        var pair = try await FleetPair.make()

        try await pair.register()
        let connected = try #require(pair.local.host.fleet.statuses.first)
        #expect(connected.destination == FleetPair.destination)
        #expect(connected.daemon == pair.remoteID)
        #expect(try pair.local.host.database.fleetHosts().first?.daemonId == pair.remoteID.uuidString.lowercased())

        let socket = pair.remoteSocket
        pair.local = try await pair.local.restarted(fleetTransport: { _ in .socket(socket) })
        try await pair.waitUntilConnected()
        let listed = try await pair.local.host.perform(FleetCommands.List())
        #expect(listed.map(\.destination) == [FleetPair.destination])
        #expect(listed.first?.daemon == pair.remoteID)

        _ = try await pair.local.host.perform(FleetCommands.Unregister(destination: FleetPair.destination))
        #expect(try await pair.local.host.perform(FleetCommands.List()).isEmpty)
        #expect(try pair.local.host.database.fleetHosts().isEmpty)
        await pair.cleanUp()
    }

    @Test func registerRefusesSomethingThatIsNotAnSSHDestination() async throws {
        let pair = try await FleetPair.make()
        await #expect(throws: CommandFailure.self) {
            _ = try await pair.local.host.perform(FleetCommands.Register(destination: "-oProxyCommand=evil"))
        }
        #expect(try pair.local.host.database.fleetHosts().isEmpty)
        await pair.cleanUp()
    }

    @Test func createTaskFromSpecCreatesAndStartsATaskWithoutALocalParent() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()

        let ref = try await pair.local.host.remoteTasks.createTask(
            spec: pair.spec("Hello line"), workers: [SpecWorker(role: "builder", name: "Builder")],
            projectId: pair.remoteProject.id!, projectName: pair.remoteProject.name, destination: FleetPair.destination, originChat: pair.originChat
        )

        let database = pair.remote.host.database
        let task = try #require(try database.task(id: ref.remoteTaskId))
        #expect(task.isTask && task.parentChatId == nil && task.projectId == pair.remoteProject.id)
        #expect(task.title == "Hello line")
        let origin = try #require(try database.taskOrigin(taskId: ref.remoteTaskId))
        #expect(origin.chatId == pair.originChat.id && origin.daemonId == pair.local.host.identity.id.uuidString.lowercased())
        #expect(try database.runs(taskId: ref.remoteTaskId).count == 1)
        let seed = try database.chatMessages(taskId: ref.remoteTaskId).first?.text ?? ""
        #expect(seed.contains("saturn://chat/\(pair.originChat.id!)?daemon=\(pair.local.host.identity.id.uuidString.lowercased())"))
        let store = SpecStore(paths: pair.remote.host.paths, database: database)
        #expect(try store.draft(projectId: task.projectId, taskId: ref.remoteTaskId)?.workers.map(\.name) == ["Builder"])

        #expect(ref.link == "saturn://chat/\(ref.remoteTaskId)?daemon=\(pair.remoteID.uuidString.lowercased())")
        let notes = try pair.local.host.database.chatMessages(taskId: pair.originChat.id!).map(\.text)
        #expect(notes.contains("Created task “Hello line” in \(pair.remoteProject.name) · SSH · \(FleetPair.destination) — \(ref.link)"))
        await pair.cleanUp()
    }

    @Test func creatingOnAnUnreachableHostFailsReadably() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        await pair.remote.host.stop()
        try await waitUntil(timeout: .seconds(10)) { pair.local.host.fleet.statuses.first?.state != .connected }

        do {
            _ = try await pair.local.host.remoteTasks.createTask(
                spec: pair.spec("Nope"), workers: nil, projectId: pair.remoteProject.id!, projectName: pair.remoteProject.name,
                destination: FleetPair.destination, originChat: pair.originChat
            )
            Issue.record("Expected the host to be unreachable")
        } catch {
            #expect(error.localizedDescription == "build-box is unreachable — reconnect it and approve again.")
        }
        #expect(try pair.local.host.database.remoteTasks(originChatId: pair.originChat.id!).isEmpty)
        await pair.cleanUp()
    }

    @Test func aWebDeviceCantCreateTasksFromSpecs() async throws {
        let pair = try await FleetPair.make()
        let port = try await pair.remote.enableRemoteAccess()
        let (token, _) = try pair.remote.pairedToken()
        let socket = pair.remote.remoteSocket(port: port, token: token)
        try await socket.handshake()
        defer { socket.close() }

        let origin = TaskOriginRef(daemon: pair.local.host.identity.id, chatId: 1)
        let created = try await socket.perform(ChatCommands.CreateTaskFromSpec(projectId: pair.remoteProject.id!, spec: pair.spec("Sneaky"), origin: origin))
        #expect(created.error?.code == .forbidden)
        let messaged = try await socket.perform(ChatCommands.MessageTask(taskId: 1, message: "hi"))
        #expect(messaged.error?.code == .forbidden)
        let registered = try await socket.perform(FleetCommands.Register(destination: "elsewhere"))
        #expect(registered.error?.code == .forbidden)
        #expect(try pair.remote.host.database.tasks(projectId: pair.remoteProject.id!).allSatisfy { $0.title != "Sneaky" })
        await pair.cleanUp()
    }

    @Test func remoteStageChangesPostReportsToTheOriginChatAndWakeItsCommander() async throws {
        let pair = try await FleetPair.make()
        let task = try pair.remoteTask("Colours")
        try await pair.register()

        try pair.askQuestion(on: task)
        try await waitUntil(timeout: .seconds(15)) { pair.reports().count == 1 }
        let link = "saturn://chat/\(task.id!)?daemon=\(pair.remoteID.uuidString.lowercased())"
        #expect(pair.reports().map(\.text) == ["Task “Colours” in \(pair.remoteProject.name) · SSH · build-box needs you — \(link)"])

        try await pair.remote.host.database.writer.write { db in
            var run = Run(projectId: task.projectId, taskId: task.id!, workflow: "small-task", status: .failed, startedAt: .now, endedAt: .now)
            try run.insert(db)
        }
        try await waitUntil(timeout: .seconds(15)) { pair.reports().count == 2 }
        #expect(pair.reports().last?.text.contains("failed — \(link)") == true)
        #expect(pair.reports().last?.title == "task-report:remote:\(pair.remoteID.uuidString.lowercased()):\(task.id!):failed")

        let owner = try #require(try pair.local.host.database.chatOwner(taskId: pair.originChat.id!))
        try await waitUntil(timeout: .seconds(15)) {
            let entries = pair.local.host.runtime.session(for: owner)?.transcript.entries ?? []
            return entries.contains { entry in
                if case .user(let text) = entry.content { return text.contains("Saturn task update") && text.contains(link) }
                return false
            }
        }
        await pair.cleanUp()
    }

    @Test func aRemoteTaskThatFinishesWakesItsCommanderWithTheFollowUpPrompt() async throws {
        let pair = try await FleetPair.make()
        let task = try pair.remoteTask("Shipped")
        try await pair.register()

        _ = try pair.remote.host.database.setFinished(taskId: task.id!, at: .now)
        try await waitUntil(timeout: .seconds(15)) { pair.reports().count == 1 }
        #expect(pair.reports().first?.title == "task-report:remote:\(pair.remoteID.uuidString.lowercased()):\(task.id!):finished")

        let ref = try #require(try pair.local.host.database.remoteTasks(originChatId: pair.originChat.id!).first)
        let prompt = RemoteTaskReports.commanderPrompt(ref, state: .finished)
        #expect(prompt.contains("pass daemon \(pair.remoteID.uuidString.lowercased())") && prompt.contains("Always end with a short message to the user"))
        let owner = try #require(try pair.local.host.database.chatOwner(taskId: pair.originChat.id!))
        try await waitUntil(timeout: .seconds(15)) {
            let entries = pair.local.host.runtime.session(for: owner)?.transcript.entries ?? []
            return entries.contains { entry in
                if case .user(let text) = entry.content { return text == prompt }
                return false
            }
        }
        await pair.cleanUp()
    }

    @Test func aFinishWhileDisconnectedIsReportedOnceAfterReconnect() async throws {
        var pair = try await FleetPair.make()
        let task = try pair.remoteTask("Overnight")
        try await pair.register()
        await pair.local.host.syncRemoteTasks()
        #expect(pair.reports().isEmpty)

        await pair.remote.host.stop()
        try await waitUntil(timeout: .seconds(10)) { pair.local.host.fleet.statuses.first?.state != .connected }
        let offline = try AppDatabase.open(at: pair.remote.paths.database)
        _ = try offline.setFinished(taskId: task.id!, at: .now)
        #expect(pair.reports().isEmpty)

        pair.remote = try await pair.remote.restarted()
        try await pair.waitUntilConnected()
        try await waitUntil(timeout: .seconds(15)) { pair.reports().count == 1 }
        #expect(pair.reports().first?.text.hasSuffix("finished — saturn://chat/\(task.id!)?daemon=\(pair.remoteID.uuidString.lowercased())") == true)

        await pair.local.host.syncRemoteTasks()
        let socket = pair.remoteSocket
        pair.local = try await pair.local.restarted(fleetTransport: { _ in .socket(socket) })
        try await pair.waitUntilConnected()
        await pair.local.host.syncRemoteTasks()
        try await Task.sleep(for: .milliseconds(100))
        #expect(pair.reports().count == 1)
        #expect(try pair.local.host.database.remoteTasks(originChatId: pair.originChat.id!).first?.lastState == "finished")
        await pair.cleanUp()
    }

    @Test func listReadAndMessageReachRemoteTasksThroughTheBridge() async throws {
        let pair = try await FleetPair.make()
        let task = try pair.remoteTask("Bridge me")
        try await pair.remote.host.database.writer.write { db in try db.execute(sql: "UPDATE taskOrigin SET daemonId = upper(daemonId)") }
        try await pair.local.host.database.writer.write { db in try db.execute(sql: "UPDATE remoteTask SET daemonId = upper(daemonId)") }
        try await pair.register()
        let owner = try pair.local.host.chatSession.ownerSession(for: pair.originChat, in: pair.localProject).agent
        let driver = pair.local.host.driver

        let listed = try await driver.receive(.listTasks, from: owner.id!)
        #expect(listed.contains("task \(task.id!) “Bridge me” in \(pair.remoteProject.name) · SSH · build-box, daemon \(pair.remoteID.uuidString.lowercased())"))
        #expect(listed.contains("stage idle"))

        let read = try await driver.receive(.readChat(ChatReadRequest(requestID: task.id!, daemon: pair.remoteID)), from: owner.id!)
        #expect(read.contains("Bridge me"))

        let sent = try await driver.receive(.messageTask(taskID: task.id!, message: "Use blue", daemon: pair.remoteID), from: owner.id!)
        #expect(sent.contains("Sent to the Pilot of task \(task.id!)"))
        try await waitUntil(timeout: .seconds(10)) {
            ((try? pair.remote.host.database.chatMessages(taskId: task.id!)) ?? []).contains { $0.text.contains("Use blue") }
        }

        await #expect(throws: HandoffError.self) {
            _ = try await driver.receive(.messageTask(taskID: 999, message: "x", daemon: pair.remoteID), from: owner.id!)
        }

        let stranger = try await pair.remote.connectedClient("stranger")
        do {
            _ = try await stranger.send(ChatCommands.MessageTask(taskId: task.id!, message: "Use red"))
            Issue.record("Expected another client to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.code == .forbidden)
        }
        stranger.stop()
        #expect(try pair.remote.host.database.chatMessages(taskId: task.id!).allSatisfy { !$0.text.contains("Use red") })
        await pair.cleanUp()
    }
    @Test func theGeneralListsDraftsAndApprovesATaskOnAnSSHHost() async throws {
        var pair = try await FleetPair.make()
        try await pair.register()
        let local = pair.local.host
        let general = try await local.perform(ChatCommands.GeneralChat())
        let globalProject = try #require(try local.database.project(id: general.projectId))
        let owner = try local.chatSession.ownerSession(for: general, in: globalProject).agent
        let name = pair.remoteProject.name

        let listed = try await local.driver.receive(.listProjects, from: owner.id!)
        #expect(listed.contains("\"host\":\"build-box\"") && listed.contains("\"id\":\(pair.remoteProject.id!),\"name\":\"\(name)\""))

        let unknown = SpecDraftRequest(title: "Nope", summary: "x", acceptanceCriteria: ["y"], draftId: "nope", project: "missing@build-box")
        await #expect(throws: HandoffError.self) { _ = try await local.driver.receive(.draftSpec(unknown), from: owner.id!) }

        let request = SpecDraftRequest(
            title: "Hello line", summary: "Add a hello line on the build box.", acceptanceCriteria: ["hello.txt exists"], verification: "cat hello.txt",
            workers: [SpecWorker(role: "builder", name: "Builder")], draftId: "hello", project: "\(name)@build-box"
        )
        _ = try await local.driver.receive(.draftSpec(request), from: owner.id!)
        func card() throws -> ChatMessage? { try local.database.chatMessages(taskId: general.id!).last { $0.kind == .specDraft } }
        let info = try #require(try card()?.specDraft)
        #expect(info.projectId == pair.remoteProject.id && info.host == FleetPair.destination)
        #expect(info.targetLabel == "\(name) · SSH · build-box")

        await pair.remote.host.stop()
        try await waitUntil(timeout: .seconds(10)) { local.fleet.statuses.first?.state != .connected }
        do {
            _ = try await local.perform(ChatCommands.ApproveSpec(chatID: general.id!, draftID: "hello"))
            Issue.record("Expected the host to be unreachable")
        } catch {
            #expect(error.localizedDescription == "build-box is unreachable — reconnect it and approve again.")
        }
        #expect(try card()?.status == .open)
        let store = SpecStore(paths: local.paths, database: local.database)
        #expect(try store.draft(projectId: general.projectId, taskId: general.id!, draftId: "hello")?.status != .approved)

        pair.remote = try await pair.remote.restarted()
        try await pair.waitUntilConnected()
        _ = try await local.perform(ChatCommands.ApproveSpec(chatID: general.id!, draftID: "hello"))

        let ref = try #require(try local.database.remoteTasks(originChatId: general.id!).first)
        let task = try #require(try pair.remote.host.database.task(id: ref.remoteTaskId))
        #expect(task.title == "Hello line" && task.parentChatId == nil && task.projectId == pair.remoteProject.id)
        #expect(try pair.remote.host.database.runs(taskId: ref.remoteTaskId).count == 1)
        #expect(try card()?.status == .started)
        let notes = try local.database.chatMessages(taskId: general.id!).map(\.text)
        #expect(notes.contains("Created task “Hello line” in \(name) · SSH · build-box — \(ref.link)"))

        try pair.askQuestion(on: task, database: pair.remote.host.database)
        try await waitUntil(timeout: .seconds(15)) {
            ((try? local.database.chatMessages(taskId: general.id!)) ?? []).contains { $0.text == "Task “Hello line” in \(name) · SSH · build-box needs you — \(ref.link)" }
        }
        await pair.cleanUp()
    }
}
