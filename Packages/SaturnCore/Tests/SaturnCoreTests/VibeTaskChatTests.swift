import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct VibeTaskChatTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()

    func fixTask(_ setup: Setup, _ chat: ChatSession, parent: Chat) async throws -> (Chat, Agent) {
        let task = try await chat.createFixTask("CHAT fix it", parentChatId: parent.id!, in: setup.project)
        try await waitUntil { base.messages(setup, task).contains { $0.kind == .agent } }
        return (task, try #require(try setup.harness.database.chatOwner(taskId: task.id!)))
    }

    func specTask(_ setup: Setup, _ chat: ChatSession, parent: Chat) async throws -> (Chat, Agent) {
        let task = try base.task(setup, parent: parent)
        try await chat.send("CHAT hi", to: task, in: setup.project)
        try await waitUntil { base.messages(setup, task).contains { $0.kind == .agent } }
        return (task, try #require(try setup.harness.database.chatOwner(taskId: task.id!)))
    }

    func draft(_ setup: Setup, _ task: Chat) throws -> SpecDocument? {
        try SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database).draft(projectId: task.projectId, taskId: task.id!)
    }

    @Test func aFixTaskIsAVibeAutoMergeTaskUnderTheCommanderChatWithItsGrill() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)
        try setup.harness.database.setPlanOptions(mode: nil, grill: .high, chatId: main.id!)

        let (task, _) = try await fixTask(setup, chat, parent: main)

        let stored = try #require(try setup.harness.database.task(id: task.id!))
        #expect(stored.planMode == .vibe && stored.grillLevel == .high && stored.autoMerge)
        #expect(stored.isTask && stored.parentChatId == main.id)
    }

    @Test func draftSpecInAVibeTaskChatIsAutoApprovedAndStartsTheRun() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)
        let (task, owner) = try await fixTask(setup, chat, parent: main)

        let reply = try await setup.driver.receive(.draftSpec(base.spec("Fix it", draftId: nil)), from: owner.id!)

        #expect(reply.contains("auto-approved the spec and started the run"))
        #expect([.approved, .inProgress].contains(try #require(try draft(setup, task)).status))
        let run = try #require(try setup.harness.database.runs(taskId: task.id!).first)
        #expect(run.isActive)
        #expect(try setup.harness.database.task(id: task.id!)?.autoMerge == true)
        try await setup.engine.cancel(run)
    }

    @Test func proposeRunInAVibeTaskChatStartsTheRun() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)
        let (task, owner) = try await fixTask(setup, chat, parent: main)

        let reply = try await setup.driver.receive(.proposal(RunProposal(title: "Fix it", brief: "Do the fix.")), from: owner.id!)

        #expect(reply.contains("Saturn started the run"))
        let run = try #require(try setup.harness.database.runs(taskId: task.id!).first)
        #expect(run.isActive)
        let proposal = try #require(base.messages(setup, task).last { $0.kind == .proposal })
        #expect(proposal.status == .started && proposal.runId == run.id)
        try await setup.engine.cancel(run)
    }

    @Test func aSpecTaskChatAndACommanderSpecStillWaitForApproval() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, commander) = try await base.mainChat(setup, chat)
        let (task, owner) = try await specTask(setup, chat, parent: main)

        let reply = try await setup.driver.receive(.draftSpec(base.spec("Side spec", draftId: nil)), from: owner.id!)
        #expect(!reply.contains("auto-approved"))
        #expect(try draft(setup, task)?.status == .draft)
        #expect(try setup.harness.database.runs(taskId: task.id!).isEmpty)

        let proposed = try await setup.driver.receive(.proposal(RunProposal(title: "Side", brief: "Do it.")), from: owner.id!)
        #expect(proposed.contains("Start button"))
        #expect(try setup.harness.database.runs(taskId: task.id!).isEmpty)

        let before = try setup.harness.database.tasks(parentChatId: main.id!).count
        _ = try await setup.driver.receive(.draftSpec(base.spec("Commander spec", draftId: "a")), from: commander.id!)
        await #expect(throws: HandoffError.self) {
            _ = try await setup.driver.receive(.createTask(draftId: "a", inline: nil), from: commander.id!)
        }
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).count == before)
    }

    @Test func onlyAVibeTaskPilotGetsTheVibeTaskSection() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)

        _ = try await specTask(setup, chat, parent: main)
        #expect(setup.harness.launches().last?.contains(PlanGuide.vibeTask) == false)

        _ = try await fixTask(setup, chat, parent: main)
        let launch = try #require(setup.harness.launches().last)
        #expect(launch.contains(PlanGuide.vibeTask) && launch.contains(PlanGuide.grill(.standard)))
        #expect(!launch.contains(PlanGuide.mode(.vibe)))
    }

    @Test func everyTaskChatGetsItsGrillLevelButOnlyVibeTasksTheVibeSection() {
        func chat(kind: RequestKind, mode: PlanMode?) -> Chat {
            Chat(projectId: 1, title: "t", body: "", source: .chat, status: .incoming, planMode: mode, grillLevel: .low, kind: kind, createdAt: .now, updatedAt: .now)
        }
        let section = PlanGuide.taskSection(for: chat(kind: .task, mode: .vibe))
        #expect(section?.contains(PlanGuide.vibeTask) == true && section?.contains(PlanGuide.grill(.low)) == true)
        #expect(section?.contains("create_task") == false)
        for mode in [nil, PlanMode.spec] {
            let planned = PlanGuide.taskSection(for: chat(kind: .task, mode: mode))
            #expect(planned?.contains(PlanGuide.grill(.low)) == true && planned?.contains(PlanGuide.vibeTask) == false)
        }
    }
}
