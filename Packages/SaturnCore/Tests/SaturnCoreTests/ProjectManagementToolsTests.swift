import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct ProjectManagementToolsTests {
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

    func owner(_ h: DaemonHarness, of chat: Chat) async throws -> Agent {
        try await ChatClearTests().sendAndWaitForReply(h, "hello", to: chat)
        return try #require(try h.host.database.chatOwner(taskId: chat.id!))
    }

    func general(_ h: DaemonHarness) async throws -> Agent {
        try await owner(h, of: try h.host.database.generalChat())
    }

    func commander(_ h: DaemonHarness) async throws -> (Agent, Project) {
        let project = try h.host.database.openProject(at: h.repo.root)
        return (try await owner(h, of: try h.host.database.ensureMainChat(projectId: project.id!)), project)
    }

    func requests(_ h: DaemonHarness) throws -> [PermissionRequest] {
        try h.host.database.writer.read { db in try PermissionRequest.fetchAll(db) }.filter { $0.capability == .manageProjects }
    }

    func pending(_ h: DaemonHarness) throws -> [PermissionRequest] {
        try requests(h).filter { $0.status == .pending }
    }

    func sent(_ h: DaemonHarness, to agentId: Int64) -> [String] {
        guard let agent = (try? h.host.database.agent(id: agentId)) ?? nil else { return [] }
        return h.host.runtime.session(for: agent)?.transcript.entries.compactMap { entry -> String? in
            if case .user(let text) = entry.content { return text }
            return nil
        } ?? []
    }

    func ask(_ h: DaemonHarness, _ action: ProjectAction, from agent: Agent) async throws -> PermissionRequest {
        let before = Set(try requests(h).map(\.id))
        let reply = try await h.host.driver.receive(.manageProject(action), from: agent.id!)
        #expect(reply.contains("Saturn asked the user") && reply.contains("End your turn"))
        return try #require(try requests(h).first { !before.contains($0.id) })
    }

    func allow(_ h: DaemonHarness, _ request: PermissionRequest, then expected: String, to agentId: Int64) async throws {
        try h.host.runtime.answerPermission(requestId: request.id!, decision: .allow)
        try await waitUntil(timeout: .seconds(20)) { sent(h, to: agentId).contains { $0.contains(expected) } }
    }

    func refusal(_ driver: AgentRunDriver, _ action: ProjectAction, from agent: Agent) async -> String {
        do {
            _ = try await driver.receive(.manageProject(action), from: agent.id!)
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    func folder(_ name: String) -> URL {
        DaemonTestPaths.shortDirectory("pm").appending(path: name, directoryHint: .isDirectory)
    }

    @Test func manageProjectsIsAlwaysAskAndNeverWrittenToTheConfig() throws {
        #expect(PermissionCapability.manageProjects.rawValue == "manage_projects")
        #expect(PermissionCapability.manageProjects.title == "Manage projects")
        #expect(!PermissionCapability.configurable.contains(.manageProjects))
        let profile = PermissionProfileDefinition(id: "p", name: "P", levels: [.manageProjects: .allow, .runShell: .allow])
        #expect(profile.level(.manageProjects) == .ask)
        #expect(!profile.hasAsk)
        let stored = #"{"id":"p","name":"P","manage_projects":"allow","run_shell":"allow"}"#
        let decoded = try JSONDecoder().decode(PermissionProfileDefinition.self, from: Data(stored.utf8))
        #expect(decoded.level(.manageProjects) == .ask && decoded.level(.runShell) == .allow)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(!encoded.contains("manage_projects"))
        for kind in [AgentKind.general, .commander, .builder] {
            #expect(PermissionPolicy(profile: PermissionsConfig().resolve(for: kind), readOnly: false).level(.manageProjects) == .ask)
        }
    }

    @Test func toolArgumentsDecodeAndASettingsPatchMergesWithClamping() throws {
        let settings = try HandoffTool.updateProjectSettings.decode(.object([
            "settings": .object(["review_capacity": .number(5), "max_concurrent_agents": .number(999)]),
        ]))
        guard case .manageProject(.updateSettings(nil, let patch)) = settings else { Issue.record("Unexpected \(settings)"); return }
        let base = ProjectSettings(maxConcurrentAgents: 2, setupScript: "make setup", basePort: 4000, runCommand: "make run")
        let merged = patch.applied(to: base)
        #expect(merged.reviewCapacity == 5 && merged.maxConcurrentAgents == AgentLimits.clamp(999))
        #expect(merged.setupScript == "make setup" && merged.basePort == 4000 && merged.runCommand == "make run")
        #expect(throws: HandoffError.self) { try HandoffTool.updateProjectSettings.decode(.object(["settings": .object([:])])) }
        #expect(try HandoffTool.createProject.decode(.object(["name": .string("api"), "parent_directory": .string("/tmp")]))
            == .manageProject(.create(name: "api", parentDirectory: "/tmp")))
        #expect(try HandoffTool.forgetProject.decode(.object([:])) == .manageProject(.forget(project: nil)))
        #expect(try HandoffTool.renameProject.decode(.object(["project": .number(7), "name": .string("web")])) == .manageProject(.rename(project: "7", name: "web")))
        let project = Project(name: "api", path: "/tmp/api", isOpen: true, createdAt: .now, lastOpenedAt: .now)
        #expect(ProjectAction.forget(project: nil).cardText(project: project)
            == "Forget project “api”: removes its chats and history from Saturn; the folder stays on disk.")
    }

    @Test func onlyTheGeneralAndTheCommanderGetTheToolsAndACommanderOnlyItsOwnProject() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (_, general, _) = try await GeneralTests().generalChat(setup, chat)
        #expect(setup.driver.tools(for: general).isSuperset(of: HandoffTool.generalProjectTools))

        let (main, commander) = try await helper.mainChat(setup, chat)
        let commanderTools = setup.driver.tools(for: commander)
        #expect(commanderTools.isSuperset(of: HandoffTool.commanderProjectTools))
        #expect(commanderTools.isDisjoint(with: [.openProject, .cloneProject, .createProject]))
        let other = try setup.harness.database.openProject(at: URL(fileURLWithPath: "/tmp/pm-other-project"))
        for reference in [other.name, String(other.id!)] {
            let refused = await refusal(setup.driver, .forget(project: reference), from: commander)
            #expect(refused.contains("only its own project") && refused.contains(reference))
        }
        #expect(await refusal(setup.driver, .open(path: "/tmp"), from: commander).contains("Only the General"))
        #expect(try await setup.harness.database.writer.read { db in try PermissionRequest.fetchAll(db) }.isEmpty)

        _ = try await setup.driver.receive(.draftSpec(helper.spec("Alpha and beta", draftId: "alpha")), from: commander.id!)
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        let database = setup.harness.database
        let run = try #require(try database.runs(taskId: task.id!).first)
        try await RunDriverTests().waitForStep(setup, run: run, "build")
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        func crewAgents() -> [Agent] { ((try? database.agents(inProject: setup.project.id!)) ?? []).filter { $0.runId == run.id && $0.kind == .builder } }
        try await waitUntil(timeout: .seconds(30)) { !crewAgents().isEmpty }
        let crew = crewAgents()
        for agent in [pilot] + crew {
            #expect(setup.driver.tools(for: agent).isDisjoint(with: HandoffTool.generalProjectTools))
            #expect(await refusal(setup.driver, .close(project: nil), from: agent).contains("Only the General and a project’s Commander"))
        }
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func createProjectWaitsForTheUserThenMakesARepoWithACommitAndOpensIt() async throws {
        try await withHarness { h in
            let general = try await general(h)
            let target = folder("api")
            let request = try await ask(h, .create(name: "api", parentDirectory: target.deletingLastPathComponent().path), from: general)
            defer { try? FileManager.default.removeItem(at: target.deletingLastPathComponent()) }

            #expect(request.scope == .once && request.status == .pending && request.rules.isEmpty)
            #expect(request.request.contains("Create project “\(target.path)”"))
            #expect(!FileManager.default.fileExists(atPath: target.path))
            let card = try #require(try h.host.database.permissionCard(requestId: request.id!))
            #expect(card.capability == .manageProjects && card.permissionStatus == .pending && card.text == request.request)

            try await allow(h, request, then: "Created project “api”", to: general.id!)
            let opened = try #require(try h.host.database.openProjects().first { URL(fileURLWithPath: $0.path).standardizedFileURL.lastPathComponent == "api" })
            let log = try await h.repo.git.run(["rev-list", "--count", "HEAD"], in: URL(fileURLWithPath: opened.path))
            #expect(log.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
            #expect(try h.host.database.permissionRequest(id: request.id!)?.scope == .once)
            #expect(try h.host.database.permissionCard(requestId: request.id!)?.permissionStatus == .allowedOnce)

            let refused = await refusal(h.host.driver, .create(name: "api", parentDirectory: target.deletingLastPathComponent().path), from: general)
            #expect(refused.contains("already exists and isn’t empty"))
            #expect(try pending(h).isEmpty)
        }
    }

    @Test func everyCallAsksAgainEvenAfterAnAllowOrAChatWideAllow() async throws {
        try await withHarness { h in
            let (commander, project) = try await commander(h)
            try h.host.database.insert(PermissionRequest(
                projectId: project.id!, agentId: commander.id!, runId: nil, taskId: commander.taskId, capability: .manageProjects,
                request: "Rename project", rules: ["*"], status: .allowed, scope: .chat, createdAt: .now
            ))

            let first = try await ask(h, .rename(project: nil, name: "renamed"), from: commander)
            #expect(first.status == .pending)
            try await allow(h, first, then: "Renamed project", to: commander.id!)
            #expect(try h.host.database.project(id: project.id!)?.name == "renamed")

            let second = try await ask(h, .rename(project: nil, name: "renamed"), from: commander)
            #expect(second.id != first.id && second.status == .pending && second.scope == .once)
            #expect(try pending(h).map(\.id) == [second.id])
            try h.host.runtime.answerPermission(requestId: second.id!, decision: .deny)
            try await waitUntil(timeout: .seconds(20)) { sent(h, to: commander.id!).contains { $0.contains("The user said no") } }
            #expect(try h.host.database.permissionCard(requestId: second.id!)?.permissionStatus == .denied)
        }
    }

    @Test func aDenialRunsNothing() async throws {
        try await withHarness { h in
            let general = try await general(h)
            let project = try h.host.database.openProject(at: h.repo.root)
            let request = try await ask(h, .forget(project: project.name), from: general)

            try h.host.runtime.answerPermission(requestId: request.id!, decision: .deny)

            try await waitUntil(timeout: .seconds(20)) { sent(h, to: general.id!).contains { $0.contains("The user said no") && $0.contains("Nothing changed") } }
            #expect(try h.host.database.project(id: project.id!)?.isOpen == true)
        }
    }

    @Test func closeKeepsChatsAndForgetRemovesThemWhileTheFolderStays() async throws {
        try await withHarness { h in
            let general = try await general(h)
            let project = try h.host.database.openProject(at: h.repo.root)
            let chat = try h.host.database.ensureMainChat(projectId: project.id!)

            try await allow(h, try await ask(h, .close(project: project.name), from: general), then: "Closed project", to: general.id!)
            #expect(try h.host.database.project(id: project.id!)?.isOpen == false)
            #expect(try h.host.database.task(id: chat.id!) != nil)
            #expect(FileManager.default.fileExists(atPath: h.repo.root.appending(path: ".git").path))

            let reopened = try h.host.database.openProject(at: h.repo.root)
            #expect(reopened.id == project.id)
            try await allow(h, try await ask(h, .forget(project: String(project.id!)), from: general), then: "Forgot project", to: general.id!)
            #expect(try h.host.database.project(id: project.id!) == nil)
            #expect(try h.host.database.task(id: chat.id!) == nil)
            #expect(FileManager.default.fileExists(atPath: h.repo.root.appending(path: ".git").path))
        }
    }

    @Test func aCommanderUpdatesItsOwnSettingsByDefault() async throws {
        try await withHarness { h in
            let (commander, project) = try await commander(h)
            var settings = project.settings
            settings.setupScript = "make setup"
            try h.host.database.updateSettings(settings, forProject: project.id!)
            let patch = ProjectSettingsPatch(maxConcurrentAgents: 999, reviewCapacity: 5)

            let request = try await ask(h, .updateSettings(project: nil, settings: patch), from: commander)
            #expect(request.request.contains("max_concurrent_agents → 999") && request.request.contains("review_capacity → 5"))
            try await allow(h, request, then: "Updated project", to: commander.id!)

            let saved = try #require(try h.host.database.project(id: project.id!)).settings
            #expect(saved.reviewCapacity == 5 && saved.maxConcurrentAgents == AgentLimits.clamp(999))
            #expect(saved.setupScript == "make setup" && saved.oversightMinutes == project.settings.oversightMinutes)
        }
    }
}
