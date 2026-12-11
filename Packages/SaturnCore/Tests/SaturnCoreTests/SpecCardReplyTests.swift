import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct SpecCardReplyTests {
    typealias Setup = WorkflowDriverTests.Setup

    func makeChat() async throws -> (Setup, ChatSession) {
        let setup = try await WorkflowDriverTests().makeSetup()
        return (setup, ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver))
    }

    func messages(_ setup: Setup, _ task: Chat) -> [ChatMessage] {
        (try? setup.harness.database.chatMessages(taskId: task.id!)) ?? []
    }

    func settledMessages(_ setup: Setup, _ trigger: String, until done: (ChatMessage) -> Bool) async throws -> [ChatMessage] {
        let chat = ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver)
        let task = try await chat.createRequest(trigger, in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains(where: done) }
        try await waitUntil { (try? setup.harness.database.chatOwner(taskId: task.id!))?.status != .working }
        try await Task.sleep(for: .milliseconds(400))
        return messages(setup, task)
    }

    @Test func theCardIsTheReplyWhenDraftSpecIsTheLastStep() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let thread = try await settledMessages(setup, "SPEC-CLOSE", until: { $0.kind == .specDraft })
        #expect(thread.map(\.kind) == [.user, .specDraft])
    }

    @Test func textBeforeDraftSpecStaysWhenTheClosingTextIsDropped() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let thread = try await settledMessages(setup, "SPEC-BEFORE", until: { $0.kind == .agent })
        #expect(thread.map(\.kind) == [.user, .specDraft, .agent])
        #expect(thread.last?.text == "BEFORE the spec.")
    }

    @Test func aFailedDraftSpecKeepsItsText() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let thread = try await settledMessages(setup, "SPEC-FAIL", until: { $0.kind == .agent })
        #expect(thread.last?.text == "FAILED to draft.")
    }

    @Test func askHumanAfterDraftSpecShowsTheCardAndTheQuestionOnly() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let chat = ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver)
        let task = try await chat.createRequest("SPEC-ASK", in: setup.project, kind: .task)
        let database = setup.harness.database
        try await waitUntil { ((try? database.openChatRequests(projectId: setup.project.id!)) ?? []).contains { $0.kind == .question } }
        try await Task.sleep(for: .milliseconds(400))
        let kinds: [ChatMessageKind] = messages(setup, task).map { $0.kind }
        #expect(kinds == [.user, .specDraft])
    }

    @Test func theRuleOnlyDropsTextAfterASuccessfulDraftWithNoLaterToolCall() {
        func events(_ steps: [ClaudeEvent]) -> SpecCardReplyRule {
            var rule = SpecCardReplyRule()
            steps.forEach { rule.observe($0) }
            return rule
        }
        let draft = ClaudeEvent.toolCall(ToolCall(id: "d", name: HandoffTool.draftSpec.qualifiedName, input: .null))
        let other = ClaudeEvent.toolCall(ToolCall(id: "o", name: "Read", input: .null))
        #expect(events([draft, .toolResult(ToolResult(toolUseID: "d", content: "", isError: false))]).dropsAssistantText)
        #expect(!events([draft, .toolResult(ToolResult(toolUseID: "d", content: "", isError: true))]).dropsAssistantText)
        #expect(!events([draft, .toolResult(ToolResult(toolUseID: "d", content: "", isError: false)), other]).dropsAssistantText)
        #expect(!events([]).dropsAssistantText)
    }

    @Test func everyPromptCarriesTheSpecCardRule() async throws {
        let rule = HandoffTool.specCardRule
        #expect(rule.contains("don't summarise the spec in the chat") && rule.contains("ask_human"))
        #expect(HandoffTool.draftSpec.description.contains(rule))
        #expect(General.prompt.contains(rule))
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let chat = ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver)
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains { $0.kind == .agent } }
        #expect(try #require(setup.harness.launches().last).contains(rule))
        #expect(AgentKind.commanderPrompt.contains(rule))
        let owner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        let reply = try await setup.driver.receive(.draftSpec(SpecDraftRequest(title: "Alpha")), from: owner.id!)
        #expect(reply.contains(rule))
    }
}
