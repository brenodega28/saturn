import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct DaemonTests {
    func makeChat(_ h: DaemonHarness) throws -> (Project, Chat) {
        let project = try h.host.database.openProject(at: h.repo.root)
        let now = Date()
        let chat = try h.host.database.insert(Chat(
            projectId: project.id!, title: "Replicate me", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        return (project, chat)
    }

    func addMessage(_ h: DaemonHarness, chat: Chat, _ text: String) throws -> ChatMessage {
        try h.host.database.insert(ChatMessage(projectId: chat.projectId, taskId: chat.id!, kind: .agent, text: text, createdAt: .now))
    }

    func rollBackLatestMigration(replicaAt url: URL) throws {
        let stale = try DatabaseQueue(path: url.path)
        try stale.writeWithoutTransaction { db in
            try db.execute(sql: "ALTER TABLE task DROP COLUMN body")
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = ?", arguments: [AppDatabase.latestMigration])
        }
        try stale.close()
    }

    func replicaChats(_ client: DaemonClient) throws -> [Chat] {
        try client.database?.writer.read { db in try Chat.fetchAll(db) } ?? []
    }

    func replicaMessages(_ client: DaemonClient, chat: Chat) -> [String] {
        ((try? client.database?.chatMessages(taskId: chat.id!)) ?? []).map(\.text)
    }

    @Test func serveTakesTheLockAcceptsAClientAndASecondServeRefuses() async throws {
        let data = DaemonTestPaths.shortDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let executable = DaemonTestPaths.saturndExecutable
        #expect(FileManager.default.isExecutableFile(atPath: executable.path))

        let first = Process()
        first.executableURL = executable
        first.arguments = ["serve", "--data-dir", data.path]
        first.standardError = FileHandle.nullDevice
        try first.run()
        defer { if first.isRunning { first.terminate() } }

        let socket = AppPaths(root: data).daemonSocket
        try await waitUntil(timeout: .seconds(20)) { FileManager.default.fileExists(atPath: socket.path) }
        let attributes = try FileManager.default.attributesOfItem(atPath: socket.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let lock = try String(contentsOf: InstanceLock.lockFile(in: AppPaths(root: data)), encoding: .utf8)
        #expect(lock.trimmingCharacters(in: .whitespacesAndNewlines) == "\(first.processIdentifier)")

        let client = DaemonClient(transport: .socket(socket), replicasDirectory: data.appending(path: "client"))
        client.start()
        defer { client.stop() }
        try await client.waitUntilConnected(timeout: .seconds(20))
        #expect(client.snapshotsReceived == 1)
        let identity = try JSONDecoder().decode(DaemonIdentity.self, from: Data(contentsOf: AppPaths(root: data).daemonIdentity))
        #expect(client.identity == identity)
        let status = try await client.send(SettingsCommands.Status())
        #expect(status.pid == first.processIdentifier)
        try await waitUntil { client.live.mcpReady }

        let second = Process()
        second.executableURL = executable
        second.arguments = ["serve", "--data-dir", data.path]
        let errors = Pipe()
        second.standardError = errors
        try second.run()
        second.waitUntilExit()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(second.terminationStatus == 75)
        #expect(message.contains("already"))
        #expect(first.isRunning)

        first.terminate()
        first.waitUntilExit()
        #expect(first.terminationStatus == 0)
        #expect(!FileManager.default.fileExists(atPath: socket.path))
    }

    @Test func aSecondHostOnTheSameDataDirectoryIsRefused() async throws {
        let h = try await DaemonHarness.make()
        let paths = h.paths
        await #expect(throws: InstanceLockError.self) {
            _ = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: HostOptions(listens: false, skipsInitialEnvironmentCheck: true))
        }
        await h.cleanUp()
    }

    @Test func startingAHostRecoversAgentsAndRunsLeftByAPreviousProcess() async throws {
        let data = DaemonTestPaths.shortDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let paths = AppPaths(root: data)
        let seeded = try AppDatabase.open(at: paths.database)
        let project = try seeded.openProject(at: repo.root)
        let now = Date()
        let chat = try seeded.insert(Chat(projectId: project.id!, title: "Left over", body: "", source: .chat, status: .running, createdAt: now, updatedAt: now))
        let agent = try seeded.insert(Agent(
            projectId: project.id!, role: AgentKind.builder.rawValue, name: "Builder 1", status: .working, processID: 999_999, createdAt: now, updatedAt: now
        ))
        let scripted = ScriptedRunDriver()
        scripted.script("plan", .hang)
        let dying = RunEngine(database: seeded, driver: scripted)
        let run = try dying.start(task: chat, project: project)
        try await waitUntil { scripted.agentCalls.count == 1 }
        _ = try await seeded.writer.write { db in
            var ghost = Run(projectId: project.id!, taskId: chat.id!, status: .running, startedAt: now)
            try ghost.insert(db)
            try db.execute(sql: "UPDATE run SET engineState = 'not json' WHERE id = ?", arguments: [ghost.id])
        }

        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: HostOptions(listens: false, runsBackgroundLoops: false, skipsInitialEnvironmentCheck: true))
        #expect(try host.database.agent(id: agent.id!)?.status == .interrupted)
        #expect(host.engine.runs[run.id!] != nil)
        #expect(host.launchProblems.contains { $0.contains("recover") })
        #expect(host.live.mcpReady)
        await host.stop()
    }

    @Test func aDataFolderFromBeforeTheDaemonKeepsItsProjectsChatsAndRuns() async throws {
        let data = DaemonTestPaths.shortDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let paths = AppPaths(root: data)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        let legacy = try DatabasePool(path: paths.database.path, configuration: configuration)
        try AppDatabase.migrator.migrate(legacy, upTo: "v25-chat-state")
        let now = Date()
        let (projectID, chatID, runID) = try await legacy.write { db -> (Int64, Int64, Int64) in
            var project = Project(name: "Legacy", path: repo.root.path, isOpen: true, createdAt: now, lastOpenedAt: now)
            try project.insert(db)
            try db.execute(
                sql: "INSERT INTO task (projectId, title, body, source, status, labels, createdAt, updatedAt) VALUES (?, 'Old chat', '', 'chat', 'done', '[]', ?, ?)",
                arguments: [project.id!, now, now]
            )
            let chatID = db.lastInsertedRowID
            var run = Run(projectId: project.id!, taskId: chatID, workflow: "feature-delivery", status: .succeeded, startedAt: now, endedAt: now, title: "Old run")
            try run.insert(db)
            try db.execute(
                sql: "INSERT INTO leadMessage (projectId, taskId, kind, text, createdAt) VALUES (?, ?, 'lead', 'Done before the update', ?)",
                arguments: [project.id!, chatID, now]
            )
            return (project.id!, chatID, run.id!)
        }
        try legacy.close()

        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: HostOptions(runsBackgroundLoops: false, skipsInitialEnvironmentCheck: true))
        let client = DaemonClient(transport: .socket(paths.daemonSocket), replicasDirectory: DaemonTestPaths.shortDirectory("ec"))
        client.start()
        try await client.waitUntilConnected()
        #expect(try client.database?.openProjects().map(\.id) == [projectID])
        #expect(try client.database?.task(id: chatID)?.title == "Old chat")
        #expect(try client.database?.run(id: runID)?.title == "Old run")
        #expect(try client.database?.chatMessages(taskId: chatID).map(\.text) == ["Done before the update"])
        client.stop()
        await host.stop()
    }

    @Test func versionPrintsTheProtocolAndBuild() async throws {
        let process = Process()
        process.executableURL = DaemonTestPaths.saturndExecutable
        process.arguments = ["version"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let version = try #require(DaemonVersion.parse(text))
        #expect(version.protocolVersion == SaturnProtocol.version)
        #expect(version.buildVersion == SaturnProtocol.buildVersion)
        #expect(version.binaryHash == DaemonBuild(executable: DaemonTestPaths.saturndExecutable)?.binaryHash)
        #expect(text.contains(#""protocolVersion":\#(SaturnProtocol.version)"#))
    }

    @Test func theReplicaSeesMessagesStepsAndPermissionsWithinASecond() async throws {
        let h = try await DaemonHarness.make()
        let (project, chat) = try makeChat(h)
        let client = try await h.connectedClient()
        defer { client.stop() }
        #expect(client.snapshotsReceived == 1)
        #expect(client.daemonVersion == SaturnProtocol.displayVersion(build: .own))
        #expect(client.database?.isReplica == true)
        #expect(try client.database?.openProjects().map(\.path) == [project.path])
        #expect(throws: (any Error).self) { try client.database?.renameProject(id: project.id!, to: "Nope") }

        let feed = PendingPermissionFeed(database: client.database!)
        feed.start()

        let message = try addMessage(h, chat: chat, "Hello from the daemon")
        let clock = ContinuousClock()
        var start = clock.now
        try await waitUntil(timeout: .seconds(1)) { replicaMessages(client, chat: chat) == [message.text] }
        print("message replicated in \(clock.now - start)")

        let run = try await h.host.database.writer.write { db -> Run in
            var run = Run(projectId: project.id!, taskId: chat.id!, workflow: "feature-delivery", status: .running, startedAt: .now)
            try run.insert(db)
            return run
        }
        start = clock.now
        let step = try h.host.database.insert(RunStep(runId: run.id!, stepId: "build", status: .running, startedAt: .now))
        try await waitUntil(timeout: .seconds(1)) { (try? client.database?.runSteps(runId: run.id!))??.map(\.status) == [.running] }
        try await h.host.database.writer.write { db in
            var finished = step
            finished.status = .succeeded
            finished.outcome = "done"
            try finished.update(db)
        }
        try await waitUntil(timeout: .seconds(1)) { (try? client.database?.runSteps(runId: run.id!))??.first?.outcome == "done" }
        print("run step replicated in \(clock.now - start)")

        start = clock.now
        try await h.host.database.writer.write { db in
            var request = PermissionRequest(
                projectId: project.id!, agentId: 1, runId: run.id, taskId: chat.id, capability: .network, request: "curl example.com",
                status: .pending, createdAt: .now
            )
            try request.insert(db)
            var card = ChatMessage(
                projectId: project.id!, taskId: chat.id!, kind: .permission, text: "curl example.com", title: "Builder 1", runId: run.id,
                createdAt: .now, permissionRequestId: request.id, permissionStatus: .pending, capability: .network
            )
            try card.insert(db)
        }
        try await waitUntil(timeout: .seconds(1)) { feed.count(projectId: project.id!) == 1 }
        print("pending permission replicated in \(clock.now - start)")
        feed.stop()
        await h.cleanUp()
    }

    @Test func aReconnectingClientResumesFromItsSequenceNumber() async throws {
        let h = try await DaemonHarness.make(retention: 5)
        let (_, chat) = try makeChat(h)
        let client = try await h.connectedClient()
        _ = try addMessage(h, chat: chat, "one")
        try await waitUntil { replicaMessages(client, chat: chat) == ["one"] }
        let seq = try #require(client.replica?.seq)

        client.stop()
        _ = try addMessage(h, chat: chat, "two")
        _ = try addMessage(h, chat: chat, "three")
        h.host.changeLog.waitUntilFlushed()
        client.start()
        try await client.waitUntilConnected()
        try await waitUntil { replicaMessages(client, chat: chat) == ["one", "two", "three"] }
        #expect(client.snapshotsReceived == 1)
        #expect(client.resyncsReceived == 0)
        #expect(try #require(client.replica?.seq) > seq)

        let identity = try #require(client.identity)
        client.stop()
        let relaunched = h.client("a", knownDaemon: identity)
        #expect(replicaMessages(relaunched, chat: chat) == ["one", "two", "three"])
        _ = try addMessage(h, chat: chat, "four")
        relaunched.start()
        try await relaunched.waitUntilConnected()
        try await waitUntil { replicaMessages(relaunched, chat: chat) == ["one", "two", "three", "four"] }
        #expect(relaunched.snapshotsReceived == 0)
        #expect(relaunched.resyncsReceived == 0)

        relaunched.stop()
        for index in 0..<20 {
            _ = try addMessage(h, chat: chat, "late \(index)")
        }
        h.host.changeLog.waitUntilFlushed()
        #expect(try #require(try h.host.changeLog.oldestSeq()) > (relaunched.replica?.seq ?? 0) + 1)
        relaunched.start()
        try await relaunched.waitUntilConnected()
        try await waitUntil { replicaMessages(relaunched, chat: chat).count == 24 }
        #expect(relaunched.resyncsReceived == 1)
        #expect(relaunched.snapshotsReceived == 1)
        relaunched.stop()
        await h.cleanUp()
    }

    @Test func aReplicaFromAnOlderSchemaGetsAFreshSnapshotInsteadOfResuming() async throws {
        let h = try await DaemonHarness.make()
        let (_, chat) = try makeChat(h)
        let client = try await h.connectedClient()
        let identity = try #require(client.identity)
        let replicaURL = try #require(client.replica?.url)
        client.stop()
        try client.replica?.close()

        try rollBackLatestMigration(replicaAt: replicaURL)

        let relaunched = h.client("a", knownDaemon: identity)
        #expect(relaunched.replica?.schema != AppDatabase.latestMigration)
        #expect(relaunched.replica?.isBehindApp == true)
        let connection = DaemonConnection(client: relaunched, replica: try #require(relaunched.replica))
        #expect(connection.needsDaemonUpgrade)
        #expect(throws: (any Error).self) { try replicaChats(relaunched) }
        relaunched.start()
        try await relaunched.waitUntilConnected()
        #expect(relaunched.snapshotsReceived == 1)
        #expect(relaunched.snapshotProgress == nil)
        #expect(relaunched.replica?.schema == AppDatabase.latestMigration)
        #expect(relaunched.replica?.isBehindApp == false)
        #expect(!connection.needsDaemonUpgrade)
        #expect(try replicaChats(relaunched).map(\.id) == [chat.id])
        relaunched.stop()
        await h.cleanUp()
    }

    @Test func onlyAKnownEarlierMigrationCountsAsOlderThanTheApp() {
        let migrations = AppDatabase.migrator.migrations
        #expect(AppDatabase.isOlderThanApp(schema: migrations[migrations.count - 2]))
        #expect(AppDatabase.isOlderThanApp(schema: "v1"))
        #expect(!AppDatabase.isOlderThanApp(schema: AppDatabase.latestMigration))
        #expect(!AppDatabase.isOlderThanApp(schema: "v99-from-a-newer-daemon"))
        #expect(!AppDatabase.isOlderThanApp(schema: nil))
    }

    @Test func transcriptsStreamAsFiles() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        defer { client.stop() }
        let transcript = h.paths.transcript(42)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "line one\n".write(to: transcript, atomically: true, encoding: .utf8)

        let whole = try await client.readFile(.transcript, id: "42")
        #expect(String(decoding: whole, as: UTF8.self) == "line one\n")

        var received = Data()
        let stream = client.file(.transcript, id: "42", follow: true)
        let appender = Task.detached {
            try await Task.sleep(for: .milliseconds(80))
            let handle = try FileHandle(forWritingTo: transcript)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("line two\n".utf8))
            try handle.close()
        }
        for try await chunk in stream {
            received.append(chunk)
            if String(decoding: received, as: UTF8.self).contains("line two") { break }
        }
        try await appender.value
        #expect(String(decoding: received, as: UTF8.self) == "line one\nline two\n")

        await #expect(throws: CommandFailure.self) { _ = try await client.readFile(.transcript, id: "999") }
        await h.cleanUp()
    }

    @Test func aConnectionShowsLiveAgentsAndTheirTranscripts() async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        let client = try await h.connectedClient()
        let connection = DaemonConnection(client: client, replica: try #require(client.replica))
        defer { connection.stop() }
        let project = try await connection.send(ProjectCommands.Open(path: h.repo.root.path))

        let ids = try await connection.send(AgentCommands.Spawn(
            projectID: project.id!, kind: .builder, count: 1, name: "Dev", model: "haiku", skills: [], pinned: false, task: "Add a world line"
        ))
        let agentID = try #require(ids.first)
        let session = try #require(connection.session(agentID: agentID))
        try await waitUntil(timeout: .seconds(20)) { session.agent.status == .idle && !session.isRunning && session.transcript.entries.count > 2 }
        let texts = session.transcript.entries.compactMap { entry -> String? in
            if case .assistant(let text) = entry.content { return text }
            return nil
        }
        #expect(texts.contains("Done"))
        #expect(session.agent.worktreeURL != nil)

        session.send("Once more")
        try await waitUntil(timeout: .seconds(20)) {
            session.transcript.entries.contains { entry in
                if case .user(let text) = entry.content { return text == "Once more" }
                return false
            }
        }
        await h.cleanUp()
    }

    @Test func createEmptyArchivesTheCurrentPilotChatSoOnlyOneStaysOpen() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        defer { client.stop() }
        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        let database = await h.host.database
        let first = try #require(try database.mainChat(projectId: projectID))
        try database.insert(ChatMessage(projectId: projectID, taskId: first.id!, kind: .user, text: "hi", createdAt: .now))

        let created = try await client.send(ChatCommands.CreateEmpty(projectID: projectID, title: "Set up", body: "Onboard"))

        #expect(created.isMainChat && created.title == "Set up" && created.body == "Onboard")
        #expect(try database.mainChat(projectId: projectID)?.id == created.id)
        #expect(try database.task(id: first.id!)?.closeReason == .archived)
        let open = try await database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task WHERE projectId = ? AND kind = 'chat' AND closedAt IS NULL", arguments: [projectID])
        }
        #expect(open == 1)
    }

    @Test func aDeliveryRunsEndToEndThroughProtocolCommands() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        let client = try await h.connectedClient()
        defer { client.stop() }

        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        try await waitUntil { (try? client.database?.openProjects())?.map(\.id) == [projectID] }
        let chat = try await client.send(ChatCommands.CreateEmpty(projectID: projectID, title: "Add alpha and beta", body: "Two files, please."))
        let run = try await client.send(RunCommands.Start(chatID: chat.id!))
        let runID = try #require(run.id)

        func hold() -> RunHold? { (try? client.database?.engineState(runId: runID))?.hold }
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .approval }
        #expect(try client.database?.chatRequests(runId: runID).map(\.kind) == [.approval])

        let owner = try #require(try client.database?.agents(inProject: projectID).first { $0.role == "pilot" && $0.runId == runID })
        try await waitUntil(timeout: .seconds(10)) { !client.live.agent(owner.id).isRunning }
        _ = try await h.host.driver.receive(.question("Which database?"), from: owner.id!)
        try await waitUntil { ((try? client.database?.openChatRequests(projectId: projectID)) ?? []).contains { $0.kind == .question } }
        let question = try #require(try client.database?.openChatRequests(projectId: projectID).first { $0.kind == .question })
        try await client.send(ApprovalCommands.AnswerQuestion(requestID: question.id!, text: "SQLite"))
        #expect(try client.database?.chatRequest(id: question.id!)?.response == "SQLite")
        try await waitUntil(timeout: .seconds(10)) { !client.live.agent(owner.id).isRunning && !client.live.agent(owner.id).isQueued }

        let planStep = try #require(try client.database?.runSteps(runId: runID).first { $0.stepId == "plan" })
        let plan = try #require(planStep.output.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) }?.plan)
        #expect(plan.tasks.map(\.title) == ["Add alpha", "Add beta"])
        let steps = try #require(try client.database?.runSteps(runId: runID))
        #expect(steps.map(\.stepId) == ["plan", "build", "checks", "gates", "check:Code Reviewer", "check:QA", "approve"])
        #expect(try client.database?.engineState(runId: runID).crew == .standard)
        let pins = try #require(try client.read { db in try Pin.fetchAll(db) })
        #expect(Set(pins.map(\.file)) == ["alpha.txt", "beta.txt"])

        try await client.send(RunCommands.ResolveApproval(runID: runID, approved: true, requestID: hold()?.requestId))
        try await waitUntil(timeout: .seconds(60)) { (try? client.database?.run(id: runID))??.status == .succeeded }
        #expect(try client.database?.runSteps(runId: runID).last?.stepId == "merge")

        let main = try await h.repo.git.run(["ls-tree", "--name-only", "main"], in: h.repo.root)
        #expect(main.contains("alpha.txt"))
        #expect(main.contains("beta.txt"))
        #expect(try client.database?.task(id: chat.id!)?.status == .done)
        let builder = try #require(try client.database?.agents(inProject: projectID).first { $0.planTaskId != nil })
        let transcript = try await client.readFile(.transcript, id: "\(builder.id!)")
        #expect(String(decoding: transcript, as: UTF8.self).contains("submit_result"))
        await h.cleanUp()
    }
}

@MainActor
@Suite(.serialized) struct HostCapabilityDaemonTests {
    @Test func openingRecheckingAndStartingARunProbeTheHostAndReplicateTheResult() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        try "expectations: [unit, screenshots]\n".write(to: TestingExpectations.file(in: h.repo.root), atomically: true, encoding: .utf8)
        var probes = 0
        h.host.chatSession.capabilities.probe = { _ in
            probes += 1
            return HostCapabilities(available: [.docker], details: [.display: "No display."], checkedAt: .now)
        }
        let client = try await h.connectedClient()
        defer { client.stop() }

        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        try await waitUntil { (try? client.database?.hostCapabilities(host: nil)) != nil }
        #expect(probes == 1)
        let status = try await client.send(ProjectCommands.Refresh(projectID: projectID))
        #expect(status.hostCapabilities?.available == [.docker])
        #expect(status.hostCapabilities?.detail(.display) == "No display.")

        let rechecked = try await client.send(ProjectCommands.RecheckHostCapabilities(projectID: projectID))
        #expect(probes == 2)
        #expect(rechecked.capabilities.available == [.docker])
        try await waitUntil {
            guard let replicated = (try? client.database?.hostCapabilities(host: nil)) ?? nil else { return false }
            return abs(replicated.checkedAt.timeIntervalSince(rechecked.capabilities.checkedAt)) < 1 && replicated.available == [.docker]
        }

        let chat = try await client.send(ChatCommands.CreateEmpty(projectID: projectID, title: "Add alpha", body: "One file."))
        let run = try await client.send(RunCommands.Start(chatID: chat.id!))
        #expect(probes == 2)
        let runID = try #require(run.id)
        try await waitUntil { (try? client.database?.effectiveExpectations(runId: runID)) != nil }
        let effective = try #require(try client.database?.effectiveExpectations(runId: runID))
        #expect(effective.downgrades.map(\.summary) == ["Screenshots → recording or terminal log"])
        try await client.send(RunCommands.Cancel(runID: runID))
        await h.cleanUp()
    }

    @Test func aFailedRecheckIsReportedAsACommandFailure() async throws {
        let h = try await DaemonHarness.make()
        h.host.chatSession.capabilities.probe = { _ in throw HostCapabilityProbeError.timedOut(seconds: 30) }
        let client = try await h.connectedClient()
        defer { client.stop() }
        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        do {
            _ = try await client.send(ProjectCommands.RecheckHostCapabilities(projectID: project.id!))
            Issue.record("Expected the recheck to fail")
        } catch let failure as CommandFailure {
            #expect(failure.message.contains("didn’t finish within 30 seconds"))
        }
        await h.cleanUp()
    }

    @Test func mergeQueueRemoveTakesATaskOutOfTheQueueAndRefusesUnknownOnes() async throws {
        let h = try await DaemonHarness.make()
        let (project, task) = try DaemonTests().makeChat(h)
        let now = Date()
        let run = try h.host.database.insert(Run(
            projectId: project.id!, taskId: task.id!, currentStep: DeliveryPipeline.mergeID, status: .queuedToMerge,
            startedAt: now, title: task.title
        ), state: RunEngineState(crew: .standard))
        let worktree = try await WorktreeManager(project: project, git: h.repo.git).create(agent: "delivery-run-\(run.id!)", slug: "replicate-me", from: "main")
        try h.host.mergeQueue.enqueue(run: run, deliveryBranch: worktree.branch!, baseBranch: "main")
        #expect(h.host.mergeQueue.entries.map(\.taskId) == [task.id!])
        #expect(RemoteAccessPolicy.allows(command: MergeQueueCommands.Remove.name))
        let client = try await h.connectedClient()

        _ = try await client.send(MergeQueueCommands.Remove(taskId: task.id!))

        #expect(try h.host.mergeQueue.item(taskId: task.id!)?.state == .removed)
        #expect(try h.host.database.run(id: run.id!)?.status == .cancelled)
        #expect(try await h.repo.git.hasCommit("refs/heads/\(worktree.branch!)", in: h.repo.root))
        #expect(h.host.mergeQueue.entries.isEmpty)
        do {
            _ = try await client.send(MergeQueueCommands.Remove(taskId: task.id!))
            Issue.record("Removing a task twice should fail")
        } catch let failure as CommandFailure {
            #expect(failure.message == "Task \(task.id!) isn’t in a merge queue.")
        }
        client.stop()
        await h.cleanUp()
    }

    @Test func mergeQueueReorderMovesNamedTasksToTheFrontAndRefusesStrangers() async throws {
        let h = try await DaemonHarness.make()
        let (project, first) = try DaemonTests().makeChat(h)
        let second = try h.host.database.insert(Chat(
            projectId: project.id!, title: "Second", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now
        ))
        for (index, task) in [first, second].enumerated() {
            let run = try h.host.database.insert(Run(
                projectId: project.id!, taskId: task.id!, currentStep: DeliveryPipeline.mergeID, status: .queuedToMerge,
                startedAt: Date(), title: task.title
            ), state: RunEngineState(crew: .standard))
            try h.host.mergeQueue.enqueue(run: run, deliveryBranch: "delivery-\(index)", baseBranch: "main")
        }
        #expect(RemoteAccessPolicy.allows(command: MergeQueueCommands.Reorder.name))
        let client = try await h.connectedClient()

        _ = try await client.send(MergeQueueCommands.Reorder(projectId: project.id!, taskIds: [second.id!, first.id!]))
        #expect(h.host.mergeQueue.entries.sorted { $0.position < $1.position }.map(\.taskId) == [second.id!, first.id!])

        try await h.host.database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = 'merging' WHERE taskId = ?", arguments: [second.id!])
        }
        _ = try await client.send(MergeQueueCommands.Reorder(projectId: project.id!, taskIds: [first.id!, second.id!]))
        #expect(try h.host.mergeQueue.item(taskId: second.id!)?.state == .merging)
        do {
            _ = try await client.send(MergeQueueCommands.Reorder(projectId: project.id!, taskIds: [first.id!, 4242]))
            Issue.record("Reordering with a task outside the queue should fail")
        } catch let failure as CommandFailure {
            #expect(failure.message == "Task 4242 isn’t waiting in this project’s merge queue.")
        }
        client.stop()
        await h.cleanUp()
    }

    @Test func mergeQueueReorderSkipsFailedEntriesInTheSentOrder() async throws {
        let h = try await DaemonHarness.make()
        let (project, _) = try DaemonTests().makeChat(h)
        var tasks: [Int64] = []
        for title in ["Alpha", "Beta", "Gamma"] {
            let chat = try h.host.database.insert(Chat(
                projectId: project.id!, title: title, body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now
            ))
            let run = try h.host.database.insert(Run(
                projectId: project.id!, taskId: chat.id!, currentStep: DeliveryPipeline.mergeID, status: .queuedToMerge,
                startedAt: Date(), title: title
            ), state: RunEngineState(crew: .standard))
            try h.host.mergeQueue.enqueue(run: run, deliveryBranch: "delivery-\(title)", baseBranch: "main")
            tasks.append(chat.id!)
        }
        let failed = tasks[0]
        try await h.host.database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = 'failed', error = 'boom' WHERE taskId = ?", arguments: [failed])
        }
        h.host.mergeQueue.refresh()
        #expect(h.host.mergeQueue.entries.contains { $0.taskId == tasks[0] && $0.state == .failed })
        let client = try await h.connectedClient()

        _ = try await client.send(MergeQueueCommands.Reorder(projectId: project.id!, taskIds: [tasks[0], tasks[2], tasks[1]]))

        let pending = try h.host.mergeQueue.pending(projectId: project.id!).sorted { $0.position < $1.position }
        #expect(pending.map(\.taskId) == [tasks[2], tasks[1]])
        #expect(try h.host.mergeQueue.item(taskId: tasks[0])?.state == .failed)
        client.stop()
        await h.cleanUp()
    }

    @Test func diffInfoCarriesPerFileCountsAndDecodesOlderPayloads() throws {
        let files = DiffInfo.numstat("3\t1\tSources/a.swift\n-\t-\tlogo.png\n")
        #expect(files == [DiffFile(path: "Sources/a.swift", added: 3, deleted: 1), DiffFile(path: "logo.png", added: 0, deleted: 0)])
        let info = DiffInfo(files: files)
        #expect(info.paths == ["Sources/a.swift", "logo.png"] && info.added == 3 && info.deleted == 1)
        let decoded = try JSONDecoder().decode(DiffInfo.self, from: JSONEncoder().encode(info))
        #expect(decoded == info)
        let legacy = try JSONDecoder().decode(DiffInfo.self, from: Data(#"{"paths":["a"],"added":2,"deleted":0}"#.utf8))
        #expect(legacy.files.isEmpty && legacy.added == 2)
    }

    @Test func antigravitySignInAndSignOutRefreshEnvironmentAndPlanLimits() async throws {
        let bin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": AntigravityEndToEndTests.fakeAgyScript,
        ])
        defer { try? FileManager.default.removeItem(at: bin) }
        try "1".write(to: bin.appending(path: "agy-logged-out"), atomically: true, encoding: .utf8)

        let data = DaemonTestPaths.shortDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        var agyLimitFetches = 0
        let host = try await SaturnHost.start(
            paths: AppPaths(root: data),
            secrets: InMemorySecretStore(),
            options: HostOptions(
                agyExecutable: bin.appending(path: "agy"),
                processEnvironment: ["FAKE_DIR": bin.path, "PATH": "\(bin.path):/usr/bin:/bin"],
                listens: false,
                runsBackgroundLoops: false,
                claudeLimits: { .signedOut },
                antigravityLimits: {
                    agyLimitFetches += 1
                    return .notInstalledLimits
                },
                skipsInitialEnvironmentCheck: true
            )
        )

        let before = await host.checkEnvironment()
        #expect(before.agyReady == false)
        #expect(before.agyAccount == nil)

        let signedIn = try await host.perform(SettingsCommands.SignInAntigravity())
        #expect(signedIn.agyReady == true)
        #expect(signedIn.agyAccount == "dev@example.com")
        #expect(signedIn.report?.agyStatus == .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: true, modelCount: 4, problem: nil))
        try await waitUntil { agyLimitFetches >= 1 }

        let signedOut = try await host.perform(SettingsCommands.SignOutAntigravity())
        #expect(signedOut.agyReady == false)
        #expect(signedOut.agyAccount == nil)
        if case .signedOut = signedOut.report?.agyStatus {} else {
            Issue.record("Expected .signedOut after logout, got \(String(describing: signedOut.report?.agyStatus))")
        }
        try await waitUntil { agyLimitFetches >= 2 }

        await host.stop()
    }

    @Test func antigravityAuthHandlesFailureTimeoutAndConcurrency() async throws {
        let bin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": AntigravityEndToEndTests.fakeAgyScript,
        ])
        defer { try? FileManager.default.removeItem(at: bin) }

        let data = DaemonTestPaths.shortDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let host = try await SaturnHost.start(
            paths: AppPaths(root: data),
            secrets: InMemorySecretStore(),
            options: HostOptions(
                agyExecutable: bin.appending(path: "agy"),
                processEnvironment: ["FAKE_DIR": bin.path, "PATH": "\(bin.path):/usr/bin:/bin"],
                listens: false,
                runsBackgroundLoops: false,
                claudeLimits: { .signedOut },
                antigravityLimits: { .notInstalledLimits },
                skipsInitialEnvironmentCheck: true
            )
        )

        // Non-zero exit reports error
        try "1".write(to: bin.appending(path: "agy-login-fail"), atomically: true, encoding: .utf8)
        do {
            _ = try await host.perform(SettingsCommands.SignInAntigravity())
            Issue.record("Expected sign-in failure")
        } catch let failure as CommandFailure {
            #expect(failure.message.contains("OAuth cancelled in browser"))
        }
        try? FileManager.default.removeItem(at: bin.appending(path: "agy-login-fail"))

        // Concurrent call is rejected while first call is in flight
        try "1".write(to: bin.appending(path: "agy-login-sleep"), atomically: true, encoding: .utf8)
        let first = Task { try await host.signInAntigravity(timeout: .seconds(5)) }
        try await Task.sleep(for: .milliseconds(100))
        do {
            _ = try await host.perform(SettingsCommands.SignOutAntigravity())
            Issue.record("Expected concurrent auth guard failure")
        } catch let failure as CommandFailure {
            #expect(failure.message.contains("already in progress"))
        }
        _ = try await first.value

        // Timeout terminates process and fails clearly
        try "5".write(to: bin.appending(path: "agy-login-sleep"), atomically: true, encoding: .utf8)
        do {
            _ = try await host.signInAntigravity(timeout: .milliseconds(250))
            Issue.record("Expected timeout failure")
        } catch let failure as CommandFailure {
            #expect(failure.message.contains("timed out"))
        }

        await host.stop()
    }
}
