import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct PlanOptionsStorageTests {
    @Test func theMigrationAddsPlanColumnsThatDefaultToSpecAndNoAutoMerge() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v40-cleared-chat-history")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt, settings) VALUES (7, 'shop', '/srv/shop', 1, 0, 0, '{}')")
            try db.execute(sql: "INSERT INTO task (id, projectId, title, body, source, status, createdAt, updatedAt) VALUES (3, 7, 'Old', '', 'chat', 'incoming', 0, 0)")
        }
        let database = try AppDatabase(queue)

        let chat = try #require(try database.task(id: 3))
        #expect(chat.planMode == nil && chat.grillLevel == nil && !chat.autoMerge)
        #expect(chat.effectivePlanMode == .spec && chat.effectiveGrillLevel == .standard)
        let columns = try database.writer.read { db in try db.columns(in: "task").map(\.name) }
        #expect(columns.contains("planMode") && columns.contains("grillLevel") && columns.contains("autoMerge"))
    }

    @Test func planFieldsRoundTripWithTheirWireNames() throws {
        let chat = Chat(projectId: 1, title: "t", body: "", source: .chat, status: .incoming, planMode: .vibe, grillLevel: .standard, autoMerge: true, createdAt: .now, updatedAt: .now)
        let json = try #require(String(data: try JSONEncoder().encode(chat), encoding: .utf8))
        #expect(json.contains(#""planMode":"vibe""#) && json.contains(#""grillLevel":"default""#) && json.contains(#""autoMerge":true"#))
        let decoded = try JSONDecoder().decode(Chat.self, from: Data(json.utf8))
        #expect(decoded.planMode == .vibe && decoded.grillLevel == .standard && decoded.autoMerge)
    }

    @Test func setPlanOptionsDecodesNullsAsUnchanged() throws {
        let json = #"{"chatID": 4, "planMode": null, "grillLevel": "high"}"#
        let command = try JSONDecoder().decode(ChatCommands.SetPlanOptions.self, from: Data(json.utf8))
        #expect(ChatCommands.SetPlanOptions.name == "chat.setPlanOptions")
        #expect(command.chatID == 4 && command.planMode == nil && command.grillLevel == .high)
    }

    @Test func aNewMainChatInheritsThePreviousChatsPlanOptions() throws {
        let database = try AppDatabase(DatabaseQueue())
        let project = try database.openProject(at: URL(fileURLWithPath: "/srv/shop"))
        let first = try database.startNewMainChat(projectId: project.id!)
        try database.setPlanOptions(mode: .vibe, grill: .high, chatId: first.id!)
        try database.setPlanOptions(mode: nil, grill: nil, chatId: first.id!)

        let next = try database.startNewMainChat(projectId: project.id!)

        #expect(next.id != first.id)
        #expect(next.planMode == .vibe && next.grillLevel == .high && !next.autoMerge)
        #expect(try database.task(id: next.id!)?.planMode == .vibe)
    }

    @Test func theGuideHasAParagraphPerGrillLevelAndMode() {
        #expect(PlanGuide.grill(.low).contains("go ahead without asking, and state the assumptions you made."))
        #expect(PlanGuide.grill(.standard).contains("ask only when a wrong guess would build the wrong thing; otherwise go ahead with a sensible default and state the assumption."))
        #expect(PlanGuide.grill(.high).contains("assume nothing, and ask about every doubt before drafting or creating work."))
        #expect(PlanGuide.grill(.high).contains("This takes precedence over every instruction to settle doubts yourself"))
        for level in [GrillLevel.low, .standard] { #expect(!PlanGuide.grill(level).contains("takes precedence")) }
        #expect(PlanGuide.mode(.spec).contains("draft_spec") && PlanGuide.mode(.spec).contains("approves"))
        #expect(PlanGuide.mode(.vibe) == PlanGuide.draftOnlyWhenAsked + " Vibe mode: don't call draft_spec. Once the user asked for work and it is clear enough for your grill level, call create_task with title, brief, summary, acceptance_criteria and workers; the task runs and merges without the user's approval. \(HandoffTool.dependsOnRule)")
        let chat = Chat(projectId: 1, title: "t", body: "", source: .chat, status: .incoming, planMode: .vibe, grillLevel: .low, createdAt: .now, updatedAt: .now)
        let section = PlanGuide.section(for: chat)
        #expect(section.contains(PlanGuide.mode(.vibe)) && section.contains(PlanGuide.grill(.low)))
    }

    @Test func theNoteNamesEachChangeAndAddsItsGuide() {
        var note = PlanOptionsNote(mode: .vibe)
        note.merge(PlanOptionsNote(grill: .high))
        let text = note.text ?? ""
        #expect(text.hasPrefix("Saturn note (not written by the user): the user switched to Vibe mode and set the grill level to High."))
        #expect(text.contains(PlanGuide.mode(.vibe)) && text.contains(PlanGuide.grill(.high)))
        #expect(PlanOptionsNote(grill: .low).text?.hasPrefix("Saturn note (not written by the user): the user set the grill level to Low.") == true)
        #expect(PlanOptionsNote().text == nil)
    }

    @Test func createTaskDecodesInlineSpecFields() throws {
        let inline = try HandoffTool.createTask.decode(.object([
            "title": .string("Add alpha"), "brief": .string("Adds alpha."), "summary": .string("Alpha."),
            "acceptance_criteria": .array([.string("alpha exists")]), "workers": .array([.object(["role": .string("builder"), "name": .string("Dev 1")])]),
            "draft_id": .string("ignored"),
        ]))
        guard case .createTask(let draftId, let request?, _) = inline else { Issue.record("no inline spec"); return }
        #expect(draftId == "ignored" && request.draftId == nil)
        #expect(request.title == "Add alpha" && request.acceptanceCriteria == ["alpha exists"] && request.workers.map(\.name) == ["Dev 1"])

        let plain = try HandoffTool.createTask.decode(.object(["draft_id": .string("beta")]))
        #expect(plain == .createTask(draftId: "beta", inline: nil))
        let untitled = try HandoffTool.createTask.decode(.object(["brief": .string("b")]))
        guard case .createTask(_, let partial?, _) = untitled else { Issue.record("no inline spec"); return }
        #expect(partial.title.isEmpty)
    }
}

@MainActor
@Suite(.serialized) struct PlanModeChatTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()

    func vibeSpec(_ title: String, brief: String = "Adds two text files.") -> SpecDraftRequest {
        var request = base.spec(title, draftId: nil)
        request.brief = brief
        return request
    }

    @Test func setPlanOptionsUpdatesOnlyGivenFieldsAndNotesTheOwner() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        let database = setup.harness.database

        try chat.setPlanOptions(mode: .vibe, grill: nil, for: main)
        try chat.setPlanOptions(mode: nil, grill: .high, for: try #require(try database.task(id: main.id!)))
        try chat.setPlanOptions(mode: nil, grill: nil, for: try #require(try database.task(id: main.id!)))

        let stored = try #require(try database.task(id: main.id!))
        #expect(stored.planMode == .vibe && stored.grillLevel == .high)
        try await chat.send("Make it so", to: stored, in: setup.project)
        try await waitUntil { base.sent(setup, to: owner).contains { $0.contains("Make it so") } }
        let prompt = try #require(base.sent(setup, to: owner).last { $0.contains("Make it so") })
        #expect(prompt.contains("Saturn note (not written by the user): the user switched to Vibe mode and set the grill level to High."))
        #expect(prompt.contains(PlanGuide.grill(.high)) && prompt.contains(PlanGuide.mode(.vibe)))

        try chat.setPlanOptions(mode: .vibe, grill: .high, for: stored)
        try await chat.send("Again", to: stored, in: setup.project)
        try await waitUntil { base.sent(setup, to: owner).contains { $0.contains("Again") } }
        #expect(base.sent(setup, to: owner).last { $0.contains("Again") }?.contains("Saturn note (not written by the user): the user switched") == false)
    }

    @Test func planOptionsAreRefusedOnATaskChat() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)
        let task = try base.task(setup, parent: main)

        #expect(throws: PlanOptionsError.notOwnerChat) { try chat.setPlanOptions(mode: .vibe, grill: nil, for: task) }
        #expect(PlanOptionsError.notOwnerChat.localizedDescription == "Plan options apply to Commander and General chats only")
        #expect(try setup.harness.database.task(id: task.id!)?.planMode == nil)
    }

    @Test func theCommanderLaunchCarriesThePlanningGuide() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)
        let launch = try #require(setup.harness.launches().last)
        #expect(launch.contains("# Planning") && launch.contains("Auto mode:") && launch.contains("Grill level Default:"))
        #expect(PlanGuide.section(for: try #require(try setup.harness.database.task(id: main.id!))).contains(PlanGuide.mode(.auto)))
    }

    @Test func aVibeCreateTaskWritesTheSpecAndStartsAnAutoMergeTaskWithoutACard() async throws {
        let (setup, chat, reviews, lavish) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        try chat.setPlanOptions(mode: .vibe, grill: nil, for: main)
        let database = setup.harness.database
        let lavishCalls = lavish.invocations.count

        let reply = try await setup.driver.receive(.createTask(draftId: "stale", inline: vibeSpec("Vibe alpha")), from: owner.id!)

        let task = try #require(try database.tasks(parentChatId: main.id!).first)
        #expect(reply.contains("Created task \(task.id!) “Vibe alpha”"))
        #expect(task.autoMerge && task.isTask)
        let document = try #require(try SpecStore(paths: setup.harness.runtime.paths, database: database).draft(projectId: task.projectId, taskId: task.id!))
        #expect([.approved, .inProgress].contains(document.status) && document.brief == "Adds two text files." && document.workers.count == 2)
        #expect(try !database.chatMessages(taskId: main.id!).contains { $0.kind == .specDraft })
        #expect(lavish.invocations.count == lavishCalls)
        let run = try #require(try database.runs(taskId: task.id!).first)
        #expect(run.isActive)
        try await setup.engine.cancel(run)
    }

    @Test func vibeAndSpecModesRefuseTheOtherFlow() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        try chat.setPlanOptions(mode: .spec, grill: nil, for: main)

        await #expect(throws: HandoffError.notAllowed(AgentRunDriver.inlineInSpecMode)) {
            _ = try await setup.driver.receive(.createTask(draftId: nil, inline: vibeSpec("Inline")), from: owner.id!)
        }
        try chat.setPlanOptions(mode: .vibe, grill: nil, for: main)
        await #expect(throws: HandoffError.notAllowed("This chat is in Vibe mode: call create_task with the work inline instead.")) {
            _ = try await setup.driver.receive(.draftSpec(base.spec("Drafted", draftId: "a")), from: owner.id!)
        }
        await #expect(throws: HandoffError.missing("brief")) {
            _ = try await setup.driver.receive(.createTask(draftId: nil, inline: vibeSpec("No brief", brief: "")), from: owner.id!)
        }
        await #expect(throws: HandoffError.missing("title")) {
            _ = try await setup.driver.receive(.createTask(draftId: "a"), from: owner.id!)
        }
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).isEmpty)
    }

    @Test func switchingModesLeavesExistingTasksAlone() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        let database = setup.harness.database
        _ = try await setup.driver.receive(.draftSpec(base.spec("Spec task", draftId: "spec")), from: owner.id!)
        let specTask = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "spec", in: setup.project)

        try chat.setPlanOptions(mode: .vibe, grill: nil, for: main)
        _ = try await setup.driver.receive(.createTask(draftId: nil, inline: vibeSpec("Vibe task")), from: owner.id!)
        let vibeTask = try #require(try database.tasks(parentChatId: main.id!).first { $0.title == "Vibe task" })
        try chat.setPlanOptions(mode: .spec, grill: nil, for: try #require(try database.task(id: main.id!)))

        #expect(try database.task(id: specTask.id!)?.autoMerge == false)
        #expect(try database.task(id: vibeTask.id!)?.autoMerge == true)
        for task in [specTask, vibeTask] {
            if let run = try database.runs(taskId: task.id!).first { try await setup.engine.cancel(run) }
        }
    }
}
