import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct SpecDenyTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()

    func card(_ setup: Setup, _ chat: Chat, draftId: String) -> ChatMessage? {
        base.messages(setup, chat).last { $0.kind == .specDraft && $0.specDraft?.draftId == draftId }
    }

    func draftStatus(_ setup: Setup, _ chat: Chat, draftId: String) throws -> SpecStatus? {
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        return try store.draft(projectId: chat.projectId, taskId: chat.id!, draftId: draftId)?.status
    }

    @Test func denyingClosesTheOnlyOpenSpec() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)

        try await chat.denySpec(chatId: main.id!, draftId: nil)

        #expect(card(setup, main, draftId: "alpha")?.status == .denied)
        #expect(try draftStatus(setup, main, draftId: "alpha") == .rejected)
        #expect(reviews.session(taskId: main.id!, draftId: "alpha") == nil)
        #expect(try setup.harness.database.openSpecDrafts(chatId: main.id!).isEmpty)
    }

    @Test func denyingByDraftIdLeavesTheOtherSpecsOpen() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Beta", draftId: "beta")), from: owner.id!)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Gamma", draftId: "gamma")), from: owner.id!)

        try await chat.denySpec(chatId: main.id!, draftId: "alpha")

        #expect(card(setup, main, draftId: "alpha")?.status == .denied)
        #expect(card(setup, main, draftId: "beta")?.status == .open)
        #expect(card(setup, main, draftId: "gamma")?.status == .open)
        #expect(try draftStatus(setup, main, draftId: "alpha") == .rejected)
        #expect(try draftStatus(setup, main, draftId: "beta") == .draft)

        try await chat.denySpec(chatId: main.id!, draftId: nil)
        #expect(card(setup, main, draftId: "gamma")?.status == .denied)
        #expect(card(setup, main, draftId: "beta")?.status == .open)
        await #expect(throws: SpecDenyError.noOpenSpec) { try await chat.denySpec(chatId: main.id!, draftId: "alpha") }
    }

    @Test func theAgentHearsTheSpecWasDeniedOnItsNextTurn() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)

        try await chat.denySpec(chatId: main.id!, draftId: "alpha")
        try await chat.send("CHAT what next", to: main, in: setup.project)

        try await waitUntil { base.sent(setup, to: owner).contains { $0.contains("what next") } }
        let turn = try #require(base.sent(setup, to: owner).last { $0.contains("what next") })
        #expect(turn.contains("The user denied the spec “Alpha”. Don't create a task from it."))
        #expect(!turn.contains("This message says why"))
        #expect(chat.takeSpecNotes(chatId: main.id!) == nil)
    }

    @Test func approvingADeniedSpecIsRefused() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)
        try await chat.denySpec(chatId: main.id!, draftId: "alpha")

        await #expect(throws: SpecDenyError.denied) { _ = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project) }

        #expect(try draftStatus(setup, main, draftId: "alpha") == .rejected)
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).isEmpty)
    }

    @Test func createTaskRefusesADeniedSpecEvenIfItsFileSaysApproved() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Beta", draftId: "beta")), from: owner.id!)
        try await chat.denySpec(chatId: main.id!, draftId: "beta")
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        var approved = try #require(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "beta"))
        approved.status = .approved
        try store.write(approved, to: store.draftURL(projectId: main.projectId, taskId: main.id!, draftId: "beta"))

        do {
            _ = try await setup.driver.receive(.createTask(draftId: "beta"), from: owner.id!)
            Issue.record("create_task should refuse a denied spec")
        } catch {
            #expect(error.localizedDescription.contains(SpecDenyError.denied.errorDescription!))
        }
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).isEmpty)
    }

    @Test func aRedraftAfterDenyCanBeApproved() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)
        try await chat.denySpec(chatId: main.id!, draftId: "alpha")
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha v2", draftId: "alpha")), from: owner.id!)

        #expect(card(setup, main, draftId: "alpha")?.status == .open)
        #expect(try draftStatus(setup, main, draftId: "alpha") == .draft)
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        #expect(task.title == "Alpha v2")
        if let run = try setup.harness.database.runs(taskId: task.id!).first { try await setup.engine.cancel(run) }
    }
}
