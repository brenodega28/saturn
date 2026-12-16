import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct MainChatTaskTests {
    typealias Setup = RunDriverTests.Setup

    func make() async throws -> (Setup, ChatSession, SpecReviews, FakeLavish) {
        try await SpecReviewTests().make()
    }

    func spec(_ title: String, draftId: String?, builders: Int = 2) -> SpecDraftRequest {
        SpecDraftRequest(
            title: title, summary: "Add two text files.", acceptanceCriteria: ["alpha.txt exists", "beta.txt exists"], verification: "ls",
            workers: (1...builders).map { SpecWorker(role: "builder", name: "Builder \($0)") }, draftId: draftId
        )
    }

    func mainChat(_ setup: Setup, _ chat: ChatSession) async throws -> (Chat, Agent) {
        let main = try await chat.createRequest("CHAT hi", in: setup.project)
        try await waitUntil { messages(setup, main).contains { $0.kind == .agent } }
        return (main, try #require(try setup.harness.database.chatOwner(taskId: main.id!)))
    }

    func messages(_ setup: Setup, _ chat: Chat) -> [ChatMessage] {
        (try? setup.harness.database.chatMessages(taskId: chat.id!)) ?? []
    }

    func sent(_ setup: Setup, to agent: Agent) -> [String] {
        setup.harness.runtime.session(for: agent)?.transcript.entries.compactMap { entry -> String? in
            if case .user(let text) = entry.content { return text }
            return nil
        } ?? []
    }

    func task(_ setup: Setup, parent: Chat, title: String = "Side task") throws -> Chat {
        try setup.harness.database.insert(Chat(
            projectId: parent.projectId, title: title, body: "Do the side thing.", source: .chat, status: .incoming,
            kind: .task, parentChatId: parent.id, createdAt: .now, updatedAt: .now
        ))
    }

    @Test func theCommanderGetsTaskToolsButNotRunTools() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)

        #expect(main.isMainChat && main.parentChatId == nil)
        #expect(try setup.harness.database.mainChat(projectId: setup.project.id!)?.id == main.id)
        let tools = setup.driver.tools(for: owner)
        #expect(tools.isSuperset(of: [.askHuman, .readChat, .listAgents, .draftSpec, .replySpec, .createTask, .listTasks, .messageTask]))
        #expect(tools.isDisjoint(with: [.proposeRun, .spawnAgent, .setChatStatus, .resolveRunHold, .messageAgent]))
        let launch = try #require(setup.harness.launches().last)
        #expect(launch.contains("The project's Commander chat"))
        #expect(launch.contains("mcp__saturn__create_task"))
        #expect(!launch.contains("mcp__saturn__propose_run"))
    }

    @Test func theCommanderDraftsTwoSpecsSideBySideEachWithItsOwnPage() async throws {
        let (setup, chat, reviews, fake) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)

        _ = try await setup.driver.receive(.draftSpec(spec("Alpha", draftId: "alpha")), from: owner.id!)
        _ = try await setup.driver.receive(.draftSpec(spec("Beta", draftId: "beta")), from: owner.id!)

        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "alpha")?.title == "Alpha")
        #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "beta")?.title == "Beta")
        #expect(store.pageURL(projectId: main.projectId, taskId: main.id!, draftId: "alpha") != store.pageURL(projectId: main.projectId, taskId: main.id!, draftId: "beta"))
        #expect(reviews.session(taskId: main.id!, draftId: "alpha") != nil && reviews.session(taskId: main.id!, draftId: "beta") != nil)
        #expect(fake.commands("open").count == 2)
        let cards = messages(setup, main).filter { $0.kind == .specDraft }
        #expect(cards.map { $0.specDraft?.draftId } == ["alpha", "beta"])
        #expect(cards.allSatisfy { $0.status == .open })
    }

    @Test func createTaskRefusesADraftTheUserHasNotApproved() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha", draftId: "alpha")), from: owner.id!)

        await #expect(throws: HandoffError.self) { _ = try await setup.driver.receive(.createTask(draftId: "alpha"), from: owner.id!) }
        await #expect(throws: HandoffError.self) { _ = try await setup.driver.receive(.createTask(draftId: "missing"), from: owner.id!) }
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).isEmpty)
    }

    @Test func approvingAMainChatSpecCreatesATaskWhoseRunPlansAndWaitsForTheModelOK() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha and beta", draftId: "alpha")), from: owner.id!)

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)

        #expect(task.isTask && task.parentChatId == main.id && task.title == "Alpha and beta")
        #expect(task.body.contains("Add two text files."))
        let database = setup.harness.database
        #expect(try database.runs(taskId: main.id!).isEmpty)
        let run = try #require(try database.runs(taskId: task.id!).first)
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        #expect(pilot.id != owner.id && pilot.runId == run.id)
        #expect(sent(setup, to: pilot).first?.contains("you are the Pilot of the task “Alpha and beta”") == true)
        #expect(messages(setup, task).first?.text.contains("Task started from") == true)
        #expect(messages(setup, main).contains { $0.text.contains("saturn://chat/\(task.id!)") })
        #expect(messages(setup, main).first { $0.kind == .specDraft }?.status == .started)

        let store = SpecStore(paths: setup.harness.runtime.paths, database: database)
        #expect(store.link(runId: run.id!)?.taskId == task.id)
        #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "alpha") == nil)
        #expect(try store.draft(projectId: main.projectId, taskId: task.id!)?.status == .inProgress)

        try await RunDriverTests().waitForStep(setup, run: run, "build")
        #expect(setup.engine.holds[run.id!] == nil)
        #expect(try database.chatRequests(taskId: main.id!).isEmpty)
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func thePilotsFirstLaunchAlreadyHasThePlanTools() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha and beta", draftId: "alpha")), from: owner.id!)

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)

        let database = setup.harness.database
        let run = try #require(try database.runs(taskId: task.id!).first)
        let subLead = try #require(try database.chatOwner(taskId: task.id!))
        try await RunDriverTests().waitForStep(setup, run: run, "build")
        let launches = setup.harness.launches().filter { $0.contains("/mcp-agent-\(subLead.id!).json") }
        #expect(!launches.isEmpty)
        #expect(launches.allSatisfy { $0.contains(HandoffTool.submitPlan.qualifiedName) })
        #expect(sent(setup, to: subLead).first?.contains("you are the Pilot") == true)
        #expect(try !database.chatMessages(taskId: task.id!).contains { $0.text.contains("ended its turn twice") })
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func createTaskWorksForAnApprovedDraft() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Beta", draftId: "beta")), from: owner.id!)
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        var approved = try #require(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "beta"))
        approved.status = .approved
        try store.write(approved, to: store.draftURL(projectId: main.projectId, taskId: main.id!, draftId: "beta"))

        let reply = try await setup.driver.receive(.createTask(draftId: "beta"), from: owner.id!)

        let task = try #require(try setup.harness.database.tasks(parentChatId: main.id!).first)
        #expect(reply.contains("Created task \(task.id!) “Beta”"))
        let run = try #require(try setup.harness.database.runs(taskId: task.id!).first)
        #expect(run.isActive)
        try await setup.engine.cancel(run)
    }

    @Test func listTasksShowsOnlyThisChatsTasksWithTheirStatus() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)
        let open = try task(setup, parent: main, title: "Open one")
        let done = try task(setup, parent: main, title: "Done one")
        try setup.harness.database.setFinished(taskId: done.id!, at: .now)
        let other = try setup.harness.database.insert(Chat(projectId: main.projectId, title: "Old", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        _ = try task(setup, parent: other, title: "Someone else’s")

        let listing = try await setup.driver.receive(.listTasks, from: owner.id!)

        #expect(listing.contains("task \(open.id!) “Open one”: status Open; stage idle"))
        #expect(listing.contains("task \(done.id!) “Done one”: status Finished; stage finished"))
        #expect(!listing.contains("Someone else’s"))
    }

    @Test func messageTaskDeliversToThatPilotAndRefusesOtherChatsTasks() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await mainChat(setup, chat)
        let mine = try task(setup, parent: main)
        let other = try setup.harness.database.insert(Chat(projectId: main.projectId, title: "Old", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        let theirs = try task(setup, parent: other)

        let reply = try await setup.driver.receive(.messageTask(taskID: mine.id!, message: "Use blue"), from: owner.id!)

        #expect(reply.contains("Sent to the Pilot of task \(mine.id!)"))
        let pilot = try #require(try setup.harness.database.chatOwner(taskId: mine.id!))
        try await waitUntil { sent(setup, to: pilot).contains { $0.contains("Use blue") } }
        #expect(sent(setup, to: pilot).first?.contains("Do the side thing.") == true)
        #expect(!sent(setup, to: owner).contains { $0.contains("Use blue") })
        await #expect(throws: HandoffError.self) { _ = try await setup.driver.receive(.messageTask(taskID: theirs.id!, message: "x"), from: owner.id!) }
        await #expect(throws: HandoffError.self) { _ = try await setup.driver.receive(.messageTask(taskID: main.id!, message: "x"), from: owner.id!) }
        #expect(try setup.harness.database.chatOwner(taskId: theirs.id!) == nil)
    }

    @Test func runHoldsAndAgentQuestionsGoToThePilotNeverTheCommander() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        setup.driver.questionWindow = .milliseconds(50)
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Routing", draftId: "routing")), from: owner.id!)
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "routing", in: setup.project)
        let database = setup.harness.database
        let run = try #require(try database.runs(taskId: task.id!).first)
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        let builder = try database.insert(Agent(projectId: main.projectId, runId: run.id, role: "builder", name: "Asker", status: .working, createdAt: .now, updatedAt: .now))

        _ = try await setup.driver.receive(.question("Which colour should alpha be?"), from: builder.id!)
        chat.handOff(RunHold(reason: .stepFailed, stepId: "build", message: "Build failed"), of: run, brief: "HOLD-BRIEF fix the build")

        try await waitUntil { sent(setup, to: pilot).contains { $0.contains("Which colour should alpha be?") } }
        try await waitUntil { sent(setup, to: pilot).contains { $0.contains("HOLD-BRIEF") } }
        #expect(!sent(setup, to: owner).contains { $0.contains("Which colour") || $0.contains("HOLD-BRIEF") })
        #expect(messages(setup, task).contains { $0.text.contains("Build failed") })
        #expect(!messages(setup, main).contains { $0.text.contains("Build failed") })
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func newMainChatArchivesTheCurrentOneAndKeepsItsTasksLinked() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await mainChat(setup, chat)
        let child = try task(setup, parent: main)
        let database = setup.harness.database

        let fresh = try database.startNewMainChat(projectId: main.projectId, reusingEmpty: true)

        #expect(fresh.id != main.id && fresh.isMainChat && !fresh.isClosed)
        #expect(try database.task(id: main.id!)?.closeReason == .archived)
        #expect(try database.mainChat(projectId: main.projectId)?.id == fresh.id)
        #expect(try database.archivedChats(projectId: main.projectId).map(\.id) == [main.id])
        #expect(try database.task(id: child.id!)?.parentChatId == main.id)
        #expect(try database.startNewMainChat(projectId: main.projectId, reusingEmpty: true).id == fresh.id)
        await #expect(throws: ChatSessionError.archivedChat) {
            try await chat.send("CHAT hello", to: try #require(try database.task(id: main.id!)), in: setup.project)
        }
    }

    @Test func commanderMessageDuringPlanWaitsUntilBuildersSpawnAndSeesThem() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        try "".write(to: setup.harness.bin.appending(path: "plan-pause"), atomically: true, encoding: .utf8)
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha and beta", draftId: "alpha")), from: owner.id!)

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        let database = setup.harness.database
        let run = try #require(try database.runs(taskId: task.id!).first)

        let submitted = setup.harness.bin.appending(path: "plan-submitted")
        try await waitUntil(timeout: .seconds(15)) { FileManager.default.fileExists(atPath: submitted.path) }

        _ = try await setup.driver.receive(.messageTask(taskID: task.id!, message: "LIST-AGENTS-NOW", daemon: nil), from: owner.id!)
        try "".write(to: setup.harness.bin.appending(path: "plan-release"), atomically: true, encoding: .utf8)

        let listed = setup.harness.bin.appending(path: "listed-agents.txt")
        try await waitUntil(timeout: .seconds(20)) { FileManager.default.fileExists(atPath: listed.path) }
        try await RunDriverTests().waitForStep(setup, run: run, "build")

        let output = try String(contentsOf: listed, encoding: .utf8)
        #expect(output.contains("Add alpha"), "Pilot should see spawned alpha builder immediately, got: \(output)")
        #expect(output.contains("Add beta"), "Pilot should see spawned beta builder immediately, got: \(output)")
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func pilotSubmittingPlanOnSeedTurnSkipsRedundantPlanPrompt() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        try "".write(to: setup.harness.bin.appending(path: "plan-on-seed"), atomically: true, encoding: .utf8)
        let (main, owner) = try await mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec("Alpha and beta", draftId: "alpha")), from: owner.id!)

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        let database = setup.harness.database
        let run = try #require(try database.runs(taskId: task.id!).first)
        let pilot = try #require(try database.chatOwner(taskId: task.id!))

        try await RunDriverTests().waitForStep(setup, run: run, "build")
        let pilotPrompts = sent(setup, to: pilot)
        #expect(pilotPrompts.contains { $0.contains("you are the Pilot of the task") })
        #expect(!pilotPrompts.contains { $0.contains("# Plan & split the task") })
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }
}
