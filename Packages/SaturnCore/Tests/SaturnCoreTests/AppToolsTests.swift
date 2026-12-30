import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct AppToolsTests {
    let helper = MainChatTaskTests()

    func withHarness(_ body: (DaemonHarness) async throws -> Void) async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        do {
            try await body(h)
        } catch {
            await h.cleanUp()
            throw error
        }
        await h.cleanUp()
    }

    func commander(_ h: DaemonHarness, runCommand: String = "echo up; sleep 30") async throws -> (Agent, Project) {
        let project = try h.host.database.openProject(at: h.repo.root)
        var settings = project.settings
        settings.runCommand = runCommand
        try h.host.database.updateSettings(settings, forProject: project.id!)
        let chat = try h.host.database.ensureMainChat(projectId: project.id!)
        try await ChatClearTests().sendAndWaitForReply(h, "hello", to: chat)
        let agent = try #require(try h.host.database.chatOwner(taskId: chat.id!))
        return (agent, try #require(try h.host.database.project(id: project.id!)))
    }

    func requests(_ h: DaemonHarness) throws -> [PermissionRequest] {
        try h.host.database.writer.read { db in try PermissionRequest.fetchAll(db) }.filter { $0.capability == .runApps }
    }

    func sent(_ h: DaemonHarness, to agentId: Int64) -> [String] {
        guard let agent = (try? h.host.database.agent(id: agentId)) ?? nil else { return [] }
        return h.host.runtime.session(for: agent)?.transcript.entries.compactMap { entry -> String? in
            if case .user(let text) = entry.content { return text }
            return nil
        } ?? []
    }

    func ask(_ h: DaemonHarness, _ action: AppToolAction, from agent: Agent) async throws -> PermissionRequest {
        let before = Set(try requests(h).map(\.id))
        let reply = try await h.host.driver.receive(.appTool(action), from: agent.id!)
        #expect(reply.contains("Saturn asked the user") && reply.contains("End your turn"))
        return try #require(try requests(h).first { !before.contains($0.id) })
    }

    func answer(_ h: DaemonHarness, _ request: PermissionRequest, _ decision: PermissionDecision, then expected: String, to agentId: Int64) async throws {
        try h.host.runtime.answerPermission(requestId: request.id!, decision: decision)
        try await waitUntil(timeout: .seconds(20)) { sent(h, to: agentId).contains { $0.contains(expected) } }
    }

    func refusal(_ driver: AgentRunDriver, _ action: AppToolAction, from agent: Agent) async -> String {
        do {
            _ = try await driver.receive(.appTool(action), from: agent.id!)
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    func start(_ name: String, command: String? = nil, project: String? = nil) -> AppToolAction {
        .start(name: name, command: command, directory: nil, port: nil, project: project)
    }

    @Test func runAppsIsAlwaysAskAndNeverWrittenToTheConfig() throws {
        #expect(PermissionCapability.runApps.rawValue == "run_apps")
        #expect(PermissionCapability.runApps.title == "Run apps")
        #expect(PermissionCapability.runApps.isAskedEveryTime)
        #expect(PermissionCapability.runApps.describe("Stop the app “web” of api.") == "stop the app “web” of api.")
        #expect(!PermissionCapability.configurable.contains(.runApps))
        let profile = PermissionProfileDefinition(id: "p", name: "P", levels: [.runApps: .allow, .runShell: .allow])
        #expect(profile.level(.runApps) == .ask)
        #expect(!profile.hasAsk)
        let stored = #"{"id":"p","name":"P","run_apps":"allow","run_shell":"allow"}"#
        let decoded = try JSONDecoder().decode(PermissionProfileDefinition.self, from: Data(stored.utf8))
        #expect(decoded.level(.runApps) == .ask && decoded.level(.runShell) == .allow)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(!encoded.contains("run_apps"))
        for kind in [AgentKind.general, .commander, .builder] {
            #expect(PermissionPolicy(profile: PermissionsConfig().resolve(for: kind), readOnly: false).level(.runApps) == .ask)
        }
    }

    @Test func runAppsAndManageProjectsAreBothAlwaysAsk() {
        #expect(PermissionCapability.alwaysAsk == [.manageProjects, .runApps])
        #expect(PermissionCapability.configurable.allSatisfy { !PermissionCapability.alwaysAsk.contains($0) })
        #expect(PermissionCapability.manageProjects.defaultLevel == .ask && PermissionCapability.runApps.defaultLevel == .ask)
    }

    @Test func toolArgumentsDecode() throws {
        #expect(try HandoffTool.listApps.decode(.object([:])) == .appTool(.list))
        #expect(try HandoffTool.startApp.decode(.object([
            "name": .string("web"), "command": .string("npm run dev"), "directory": .string("web"), "port": .number(5173), "project": .number(3),
        ])) == .appTool(.start(name: "web", command: "npm run dev", directory: "web", port: 5173, project: "3")))
        #expect(try HandoffTool.stopApp.decode(.object(["name": .string("web")])) == .appTool(.stop(name: "web", project: nil)))
        #expect(try HandoffTool.appLogs.decode(.object(["name": .string("web"), "lines": .number(20)])) == .appTool(.logs(name: "web", lines: 20, project: nil)))
        #expect(throws: HandoffError.self) { try HandoffTool.startApp.decode(.object([:])) }
        #expect(throws: HandoffError.self) { try HandoffTool.stopApp.decode(.object(["name": .string("  ")])) }
        #expect(AppToolAction.start(name: "web", command: "npm run dev", directory: "web", port: 5173, project: nil).cardText(project: "api")
            == "Start the app “web” for api: `npm run dev` in web on port 5173.")
        #expect(AppToolAction.stop(name: "web", project: nil).cardText(project: "api") == "Stop the app “web” of api.")
        #expect(HandoffTool.commanderAppTools == [.listApps, .startApp, .stopApp, .appLogs])
    }

    @Test func startWaitsForTheUserThenRunsTheProjectsCommand() async throws {
        try await withHarness { h in
            let (commander, project) = try await commander(h)
            let request = try await ask(h, start("web"), from: commander)
            #expect(request.scope == .once && request.status == .pending && request.rules.isEmpty)
            #expect(request.request == "Start the app “web” for \(project.name): the project’s run command.")
            #expect(h.host.apps.instances(projectId: project.id!).isEmpty)
            let card = try #require(try h.host.database.permissionCard(requestId: request.id!))
            #expect(card.capability == .runApps && card.permissionStatus == .pending && card.text == request.request)

            try await answer(h, request, .allow, then: "The user allowed it. “web” is", to: commander.id!)
            let instance = try #require(h.host.apps.instance(projectId: project.id!, name: "web"))
            #expect(instance.command == "echo up; sleep 30" && instance.isActive)
            #expect(try h.host.database.permissionCard(requestId: request.id!)?.permissionStatus == .allowedOnce)

            let list = try await h.host.driver.receive(.appTool(.list), from: commander.id!)
            #expect(list.contains("“web” is") && list.contains("echo up; sleep 30"))
            try await waitUntil { (try? h.host.apps.logs(projectId: project.id!, name: "web"))?.contains { $0.text == "up" } == true }
            let logs = try await h.host.driver.receive(.appTool(.logs(name: "web", lines: 5, project: nil)), from: commander.id!)
            #expect(logs.contains("up"))
            #expect(try requests(h).count == 1)
        }
    }

    @Test func everyCallAsksAgainEvenAfterAnAllowOrAChatWideAllow() async throws {
        try await withHarness { h in
            let (commander, project) = try await commander(h)
            try h.host.database.insert(PermissionRequest(
                projectId: project.id!, agentId: commander.id!, runId: nil, taskId: commander.taskId, capability: .runApps,
                request: "Start the app", rules: ["*"], status: .allowed, scope: .chat, createdAt: .now
            ))

            let first = try await ask(h, start("web"), from: commander)
            #expect(first.status == .pending)
            try await answer(h, first, .allow, then: "The user allowed it.", to: commander.id!)

            let stop = try await ask(h, .stop(name: "web", project: nil), from: commander)
            #expect(stop.id != first.id && stop.status == .pending && stop.scope == .once)
            #expect(h.host.apps.instance(projectId: project.id!, name: "web")?.isActive == true)
            try await answer(h, stop, .allow, then: "“web” is stopped", to: commander.id!)

            let again = try await ask(h, start("web"), from: commander)
            #expect(again.status == .pending && Set([first.id, stop.id, again.id]).count == 3)
            #expect(try requests(h).filter { $0.status == .pending }.map(\.id) == [again.id])
            try h.host.runtime.answerPermission(requestId: again.id!, decision: .deny)
        }
    }

    @Test func aDenialRunsNothing() async throws {
        try await withHarness { h in
            let (commander, project) = try await commander(h)
            let request = try await ask(h, start("web"), from: commander)
            try await answer(h, request, .deny, then: "The user said no to:", to: commander.id!)
            #expect(sent(h, to: commander.id!).contains { $0.contains("Nothing was started or stopped") })
            #expect(h.host.apps.instances(projectId: project.id!).isEmpty)
            #expect(try h.host.database.permissionCard(requestId: request.id!)?.permissionStatus == .denied)
        }
    }

    @Test func anotherProjectIsRefusedWithoutACard() async throws {
        try await withHarness { h in
            let (commander, project) = try await commander(h)
            let other = try h.host.database.openProject(at: URL(fileURLWithPath: "/tmp/apps-other-project"))
            for reference in [other.name, String(other.id!)] {
                for action in [start("web", project: reference), .stop(name: "web", project: reference), .logs(name: "web", lines: nil, project: reference)] {
                    let refused = await refusal(h.host.driver, action, from: commander)
                    #expect(refused.contains("only its own project’s apps") && refused.contains(reference))
                }
            }
            #expect(try requests(h).isEmpty)
            #expect(h.host.apps.instances(projectId: other.id!).isEmpty)
            _ = try await ask(h, start("web", project: project.name), from: commander)
            _ = try await ask(h, start("api", project: String(project.id!)), from: commander)
        }
    }

    @Test func listAndLogsNeedNoCard() async throws {
        try await withHarness { h in
            let (commander, _) = try await commander(h)
            let list = try await h.host.driver.receive(.appTool(.list), from: commander.id!)
            #expect(list.contains("No apps"))
            let missing = await refusal(h.host.driver, .logs(name: "web", lines: nil, project: nil), from: commander)
            #expect(missing.contains("no app named “web”"))
            #expect(try requests(h).isEmpty)
        }
    }

    @Test func onlyTheCommanderGetsTheTools() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (_, general, _) = try await GeneralTests().generalChat(setup, chat)
        #expect(setup.driver.tools(for: general).isDisjoint(with: HandoffTool.commanderAppTools))
        #expect(await refusal(setup.driver, .list, from: general).contains("Only a project’s Commander"))

        let (main, commander) = try await helper.mainChat(setup, chat)
        #expect(setup.driver.tools(for: commander).isSuperset(of: HandoffTool.commanderAppTools))

        _ = try await setup.driver.receive(.draftSpec(helper.spec("Alpha and beta", draftId: "alpha")), from: commander.id!)
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        let database = setup.harness.database
        let run = try #require(try database.runs(taskId: task.id!).first)
        try await RunDriverTests().waitForStep(setup, run: run, "build")
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        func crewAgents() -> [Agent] { ((try? database.agents(inProject: setup.project.id!)) ?? []).filter { $0.runId == run.id && $0.kind == .builder } }
        try await waitUntil(timeout: .seconds(30)) { !crewAgents().isEmpty }
        for agent in [pilot] + crewAgents() {
            #expect(setup.driver.tools(for: agent).isDisjoint(with: HandoffTool.commanderAppTools))
            #expect(await refusal(setup.driver, start("web"), from: agent).contains("Only a project’s Commander"))
        }
        #expect(try await setup.harness.database.writer.read { db in try PermissionRequest.fetchAll(db) }.filter { $0.capability == .runApps }.isEmpty)
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func daemonCommandsStartListReadAndStopWithProjectDefaults() async throws {
        try await withHarness { h in
            let client = try await h.connectedClient()
            defer { client.stop() }
            let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
            let projectID = try #require(project.id)
            do {
                _ = try await client.send(AppCommands.Start(projectID: projectID, name: "web"))
                Issue.record("Expected a missing command to fail")
            } catch let failure as CommandFailure {
                #expect(failure.message.contains("run command"))
            }

            var settings = project.settings
            settings.runCommand = "echo port=$PORT; sleep 30"
            settings.basePort = 4567
            try h.host.database.updateSettings(settings, forProject: projectID)
            let started = try await client.send(AppCommands.Start(projectID: projectID, name: "web"))
            #expect(started.projectId == projectID && started.name == "web" && started.command == settings.runCommand)
            #expect(URL(fileURLWithPath: started.directory).standardizedFileURL == h.repo.root.standardizedFileURL)
            #expect(started.state == .starting || started.state == .running)
            let group = try #require(h.host.apps.processGroup(projectId: projectID, name: "web"))

            do {
                _ = try await client.send(AppCommands.Start(projectID: projectID, name: "web"))
                Issue.record("Expected a duplicate to fail")
            } catch let failure as CommandFailure {
                #expect(failure.message.contains("already running"))
            }
            let custom = try await client.send(AppCommands.Start(projectID: projectID, name: "api", command: "echo api; sleep 30", directory: ".", port: 4600))
            #expect(custom.command == "echo api; sleep 30")
            #expect(try await client.send(AppCommands.List(projectID: projectID)).map(\.name) == ["web", "api"])

            try await waitUntil { (try? h.host.apps.logs(projectId: projectID, name: "web"))?.contains { $0.text == "port=4567" } == true }
            let logs = try await client.send(AppCommands.Logs(projectID: projectID, name: "web", limit: 1))
            #expect(logs.count == 1)

            let stopped = try await client.send(AppCommands.Stop(projectID: projectID, name: "web"))
            #expect(stopped.state == .stopped)
            #expect(!AppInstanceManagerTests.isGroupAlive(group))
            do {
                _ = try await client.send(AppCommands.Stop(projectID: projectID, name: "nope"))
                Issue.record("Expected an unknown name to fail")
            } catch let failure as CommandFailure {
                #expect(failure.message.contains("no app named “nope”"))
            }
        }
    }

    @Test func clientsHearAppInstancesEvents() async throws {
        try await withHarness { h in
            let project = try h.host.database.openProject(at: h.repo.root)
            var heard: [[AppInstance]] = []
            let previous = h.host.apps.onChange
            h.host.apps.onChange = { projectId, instances in
                previous?(projectId, instances)
                if projectId == project.id { heard.append(instances) }
            }
            _ = try await h.host.startApp(projectId: project.id!, name: "web", command: "sleep 30", directory: nil, port: nil)
            _ = try await h.host.stopApp(projectId: project.id!, name: "web")
            #expect(heard.first?.first?.state == .starting || heard.first?.first?.state == .running)
            #expect(heard.last?.first?.state == .stopped)
        }
    }

    @Test func sshProjectsGetAClearError() async throws {
        try await withHarness { h in
            let remote = try await h.host.database.writer.write { db in
                var project = Project(name: "remote", path: "/srv/remote", host: "box", isOpen: true, createdAt: .now, lastOpenedAt: .now,
                                      settings: ProjectSettings(runCommand: "sleep 30"))
                try project.insert(db)
                return project
            }
            await #expect {
                _ = try await h.host.startApp(projectId: remote.id!, name: "web", command: nil, directory: nil, port: nil)
            } throws: { error in
                error.localizedDescription.contains("opened over SSH")
            }
            #expect(h.host.apps.instances(projectId: remote.id!).isEmpty)
        }
    }

    @Test func shuttingDownTheDaemonEndsEveryAppGroup() async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        let project = try h.host.database.openProject(at: h.repo.root)
        _ = try await h.host.startApp(projectId: project.id!, name: "web", command: "trap '' TERM; sleep 30", directory: nil, port: nil)
        _ = try await h.host.startApp(projectId: project.id!, name: "api", command: "sleep 30 & sleep 30", directory: nil, port: nil)
        let groups = try ["web", "api"].map { try #require(h.host.apps.processGroup(projectId: project.id!, name: $0)) }
        #expect(groups.allSatisfy(AppInstanceManagerTests.isGroupAlive))
        await h.cleanUp()
        #expect(!groups.contains(where: AppInstanceManagerTests.isGroupAlive))
    }
}
