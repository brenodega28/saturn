import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct GlobalLeadTests {
    typealias Setup = WorkflowDriverTests.Setup
    let helper = MainChatTaskTests()

    func home(_ setup: Setup) throws -> URL {
        let home = setup.harness.data.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    func globalChat(_ setup: Setup, _ chat: LeadChat) async throws -> (Chat, Agent, Project) {
        let global = try setup.harness.database.globalProject(home: try home(setup))
        let main = try await chat.createRequest("CHAT hi", in: global)
        try await waitUntil { helper.messages(setup, main).contains { $0.kind == .lead } }
        return (main, try #require(try setup.harness.database.leadAgent(taskId: main.id!)), global)
    }

    func spec(_ title: String, draftId: String, project: String?) -> SpecDraftRequest {
        SpecDraftRequest(
            title: title, summary: "Add a text file.", acceptanceCriteria: ["alpha.txt exists"], verification: "ls",
            workers: [SpecWorker(role: "builder", name: "Builder 1")], draftId: draftId, project: project
        )
    }

    func refusal(_ setup: Setup, _ message: HandoffMessage, from agent: Agent) async -> String {
        do {
            _ = try await setup.driver.receive(message, from: agent.id!)
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    @Test func theMigrationAddsAProjectKindThatDefaultsToProject() throws {
        let queue = try DatabaseQueue()
        var migrator = AppDatabase.migrator
        try migrator.migrate(queue, upTo: "v33-chat-tasks")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (name, path, isOpen, createdAt, lastOpenedAt) VALUES ('old', '/tmp/old', 1, ?, ?)", arguments: [Date(), Date()])
        }
        migrator = AppDatabase.migrator
        try migrator.migrate(queue)
        let database = try AppDatabase(queue)

        #expect(try database.openProjects().map(\.kind) == [.project])
        #expect(try database.existingGlobalProject() == nil)
    }

    @Test func theGlobalProjectIsCreatedOnceAndHiddenFromEveryProjectList() throws {
        let database = try AppDatabase.inMemory()
        let repo = try database.openProject(at: URL(fileURLWithPath: "/tmp/global-lead-repo"))
        let home = URL(fileURLWithPath: "/tmp/global-lead-home")

        let global = try database.globalProject(home: home)

        #expect(global.isGlobal && global.isOpen && global.name == "All projects" && global.path == home.path)
        #expect(try database.globalProject(home: home).id == global.id)
        #expect(try database.existingGlobalProject()?.id == global.id)
        #expect(try database.openProjects().map(\.id) == [repo.id])
        #expect(try database.recentProjects().map(\.id) == [repo.id])
        #expect(try database.liveProjects().map(\.id) == [repo.id, global.id])

        let opened = try database.openProject(at: home)
        #expect(!opened.isGlobal && opened.id != global.id && opened.path == home.path)
        #expect(try database.existingGlobalProject()?.path == home.path + "/")
        #expect(Set(try database.openProjects().map(\.id)) == [repo.id, opened.id])

        let chat = try database.globalChat()
        #expect(chat.projectId == global.id && chat.isMainChat)
        #expect(try database.globalChat().id == chat.id)
    }

    @Test func aProjectAlreadyAtTheHomePathKeepsItsRowAndChats() throws {
        let database = try AppDatabase.inMemory()
        let home = URL(fileURLWithPath: "/tmp/global-lead-home")
        let mine = try database.openProject(at: home)
        let chat = try database.insert(Chat(projectId: mine.id!, title: "Dotfiles", body: "", source: .chat, status: .incoming, kind: .task, createdAt: .now, updatedAt: .now))

        let global = try database.globalProject(home: home)

        #expect(global.id != mine.id && global.isGlobal && global.path == home.path + "/")
        let kept = try #require(try database.project(id: mine.id!))
        #expect(!kept.isGlobal && kept.name == mine.name && kept.path == home.path)
        #expect(try database.openProjects().map(\.id) == [mine.id])
        #expect(try database.task(id: chat.id!)?.projectId == mine.id)
        #expect(try database.openProject(at: home).id == mine.id)
        #expect(try database.globalProject(home: home).id == global.id)
    }

    @Test func newGlobalChatArchivesTheCurrentOneIntoHistory() throws {
        let database = try AppDatabase.inMemory()
        let global = try database.globalProject(home: URL(fileURLWithPath: "/tmp/global-lead-home"))
        let first = try database.globalChat()
        try database.insert(LeadMessage(projectId: global.id!, taskId: first.id!, kind: .user, text: "hi", createdAt: .now))

        let fresh = try database.startNewMainChat(projectId: global.id!, reusingEmpty: true)

        let current = try database.globalChat()
        #expect(fresh.id != first.id && current.id == fresh.id)
        #expect(try database.archivedChats(projectId: global.id!).map(\.id) == [first.id])
    }

    @Test func theGlobalLeadWorksFromHomeWithEditToolsAndTheGlobalChatTools() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (_, lead, global) = try await globalChat(setup, chat)

        #expect(!lead.readOnly && lead.kind == .lead && lead.model == "opus" && lead.worktreePath == nil)
        #expect(setup.driver.tools(for: lead) == GlobalLead.tools)
        #expect(GlobalLead.tools.isDisjoint(with: [.openWorktree, .spawnAgent, .proposeRun, .messageAgent, .listAgents]))
        let turn = try setup.harness.runtime.turnSetup(for: lead)
        #expect(turn.directory.path == global.path && !turn.readOnly)
        #expect(turn.mode == .standard)
        let policy = try #require(turn.permissions)
        #expect(policy.profile.id == GlobalLead.permissionProfileID)
        #expect(policy.level(.editFiles) == .ask && policy.level(.runShell) == .allow && policy.level(.network) == .allow)
        #expect(!policy.writeGuard.guardsSourceOnly)
        #expect(policy.shellNeeds("ls ~/Downloads", directory: global.path).isEmpty)
        let launch = try #require(setup.harness.launches().last)
        #expect(launch.contains("The Lead for all projects"))
        #expect(launch.contains("mcp__saturn__list_projects"))
        #expect(!launch.contains("mcp__saturn__open_worktree"))
        #expect(!launch.contains("You never edit code yourself"))
    }

    @Test func theGlobalLeadRoleIsOverridableInTheHomeSaturnFolder() throws {
        let preferences = ProjectPreferences(roleModels: [GlobalLead.roleID: "sonnet"], rolePermissionModes: [GlobalLead.roleID: .supervised])
        #expect(preferences.globalLeadRole.model == "sonnet" && preferences.globalLeadRole.permissionMode == .supervised)
        #expect(ProjectPreferences().globalLeadRole.model == "opus" && ProjectPreferences().globalLeadRole.permissionMode == .standard)
        #expect(ProjectPreferences().role(for: .lead).model == AgentKind.lead.defaultModel)
    }

    @Test func listProjectsReturnsOpenLocalProjectsForTheGlobalLeadOnly() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (_, lead, _) = try await globalChat(setup, chat)
        _ = try setup.harness.database.openRemoteProject(path: "/srv/app", host: "box")

        let listing = try await setup.driver.receive(.listProjects, from: lead.id!)

        let projects = try JSONDecoder().decode([[String: JSONValue]].self, from: Data(listing.utf8))
        #expect(projects.map { $0["id"]?.int } == [Int(setup.project.id!)])
        #expect(projects.first?["name"]?.string == setup.project.name && projects.first?["path"]?.string == setup.project.path)
        #expect(projects.first?["host"] == .null)

        let (_, projectLead) = try await helper.mainChat(setup, chat)
        #expect(!setup.driver.tools(for: projectLead).contains(.listProjects))
        #expect(await refusal(setup, .listProjects, from: projectLead).contains("Only the global Lead"))
    }

    @Test func draftSpecInTheGlobalChatNeedsAKnownLocalProject() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, lead, _) = try await globalChat(setup, chat)
        _ = try setup.harness.database.openRemoteProject(path: "/srv/app", host: "box")
        let open = "Open projects: \(setup.project.name) (id \(setup.project.id!)"

        let missing = await refusal(setup, .draftSpec(spec("Alpha", draftId: "alpha", project: nil)), from: lead)
        #expect(missing.contains("pass `project`") && missing.contains(open))
        let unknown = await refusal(setup, .draftSpec(spec("Alpha", draftId: "alpha", project: "nope")), from: lead)
        #expect(unknown.contains("no open project “nope”") && unknown.contains(open))
        let remote = await refusal(setup, .draftSpec(spec("Alpha", draftId: "alpha", project: "app")), from: lead)
        #expect(remote.contains("can’t create tasks there yet") && remote.contains(open))
        #expect(!helper.messages(setup, main).contains { $0.kind == .specDraft })

        _ = try await setup.driver.receive(.draftSpec(spec("Alpha", draftId: "alpha", project: setup.project.name.uppercased())), from: lead.id!)
        _ = try await setup.driver.receive(.draftSpec(spec("Beta", draftId: "beta", project: String(setup.project.id!))), from: lead.id!)

        let cards = helper.messages(setup, main).compactMap(\.specDraft)
        #expect(cards.map(\.projectId) == [setup.project.id, setup.project.id])
        #expect(cards.map(\.projectName) == [setup.project.name, setup.project.name])
        #expect(try setup.harness.database.specDraftTarget(chatId: main.id!, draftId: "beta") == setup.project.id)
    }

    @Test func projectLeadsCantTargetAnotherProject() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, lead) = try await helper.mainChat(setup, chat)

        #expect(await refusal(setup, .draftSpec(spec("Alpha", draftId: "alpha", project: "x")), from: lead).contains("only works in the global Lead chat"))
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha", draftId: "alpha", project: nil)), from: lead.id!)
        #expect(helper.messages(setup, main).compactMap(\.specDraft).map(\.projectId) == [nil])
    }

    @Test func approvingAGlobalSpecCreatesATaskInTheTargetProject() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, lead, global) = try await globalChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha file", draftId: "alpha", project: setup.project.name)), from: lead.id!)

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: global)

        let database = setup.harness.database
        #expect(task.isTask && task.projectId == setup.project.id && task.parentChatId == main.id && task.workflow == "feature-delivery")
        let run = try #require(try database.runs(taskId: task.id!).first)
        #expect(run.projectId == setup.project.id)
        let subLead = try #require(try database.leadAgent(taskId: task.id!))
        #expect(subLead.projectId == setup.project.id && subLead.readOnly && subLead.id != lead.id)
        #expect(helper.messages(setup, main).contains { $0.text.contains("saturn://chat/\(task.id!)") && $0.projectId == global.id })
        #expect(try database.tasks(projectId: setup.project.id!).map(\.id) == [task.id])
        let store = SpecStore(paths: setup.harness.runtime.paths, database: database)
        #expect(try store.draft(projectId: setup.project.id!, taskId: task.id!)?.title == "Alpha file")
        #expect(try store.draft(projectId: global.id!, taskId: main.id!, draftId: "alpha") == nil)

        let listing = try await setup.driver.receive(.listTasks, from: lead.id!)
        #expect(listing.contains("task \(task.id!) “Alpha file”"))
        #expect(try await setup.driver.receive(.messageTask(taskID: task.id!, message: "Use blue"), from: lead.id!).contains("Sent to the sub-lead"))
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func createTaskFromTheGlobalChatRunsInTheDraftsProject() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, lead, global) = try await globalChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Beta", draftId: "beta", project: setup.project.name)), from: lead.id!)
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        var approved = try #require(try store.draft(projectId: global.id!, taskId: main.id!, draftId: "beta"))
        approved.status = .approved
        try store.write(approved, to: store.draftURL(projectId: global.id!, taskId: main.id!, draftId: "beta"))

        let reply = try await setup.driver.receive(.createTask(draftId: "beta"), from: lead.id!)

        let task = try #require(try setup.harness.database.tasks(parentChatId: main.id!).first)
        #expect(reply.contains("Created task \(task.id!) “Beta”") && task.projectId == setup.project.id)
        let run = try #require(try setup.harness.database.runs(taskId: task.id!).first)
        #expect(run.isActive && run.projectId == setup.project.id)
        try await setup.engine.cancel(run)
    }

    @Test func taskReportsLandInTheGlobalChatAndWakeTheGlobalLead() async throws {
        let (setup, chat, reviews, _) = try await helper.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, lead, global) = try await globalChat(setup, chat)
        let database = setup.harness.database
        let task = try database.insert(Chat(
            projectId: setup.project.id!, title: "Elsewhere", body: "Do it.", source: .chat, status: .incoming,
            kind: .task, parentChatId: main.id, createdAt: .now, updatedAt: .now
        ))

        try database.setFinished(taskId: task.id!, at: .now)

        try await waitUntil { helper.messages(setup, main).contains { $0.title == "task-report:\(task.id!):finished" } }
        let report = try #require(helper.messages(setup, main).first { $0.title == "task-report:\(task.id!):finished" })
        #expect(report.projectId == global.id && report.text == "Task “Elsewhere” finished — saturn://chat/\(task.id!)")
        try await waitUntil { helper.sent(setup, to: lead).contains { $0.contains("Saturn task update") && $0.contains("finished") } }
    }
}

@MainActor
@Suite(.serialized) struct GlobalChatCommandTests {
    @Test func clientsGetAndRenewTheGlobalChatWithoutSeeingItsProject() async throws {
        let h = try await DaemonHarness.make()
        defer { Task { await h.cleanUp() } }
        let project = try await h.host.perform(ProjectCommands.Open(path: h.repo.root.path))

        let chat = try await h.host.perform(ChatCommands.GlobalChat())
        let again = try await h.host.perform(ChatCommands.GlobalChat())
        let global = try #require(try h.host.database.existingGlobalProject())

        #expect(chat.id == again.id && chat.projectId == global.id && chat.isMainChat)
        #expect(try h.host.database.openProjects().map(\.id) == [project.id])
        try h.host.database.insert(LeadMessage(projectId: global.id!, taskId: chat.id!, kind: .user, text: "hi", createdAt: .now))

        let fresh = try await h.host.perform(ChatCommands.NewGlobalChat())

        #expect(fresh.id != chat.id && fresh.projectId == global.id)
        #expect(try h.host.database.archivedChats(projectId: global.id!).map(\.id) == [chat.id])
        #expect(try await h.host.perform(ChatCommands.MainChat(projectID: global.id!)).id == fresh.id)
    }

    @Test func theGlobalLeadsSessionReachesTheLiveState() async throws {
        let h = try await DaemonHarness.make()
        defer { Task { await h.cleanUp() } }
        let chat = try await h.host.perform(ChatCommands.GlobalChat())
        _ = try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "CHAT what's in Downloads?"))
        let lead = try #require(try h.host.database.leadAgent(taskId: chat.id!))

        try await waitUntil {
            h.host.publishLive()
            return h.host.live.agents[lead.id!].map { $0.isRunning || $0.isQueued } == true
        }
    }
}
