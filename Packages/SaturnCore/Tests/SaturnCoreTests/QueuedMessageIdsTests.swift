import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct QueuedMessageIdsTests {
    func setMode(_ h: DaemonHarness, _ mode: String) throws {
        try mode.write(to: h.bin.appending(path: "mode"), atomically: true, encoding: .utf8)
    }

    func userMessageIds(_ h: DaemonHarness, chat: Chat) throws -> [Int64] {
        try h.host.database.chatMessages(taskId: chat.id!).filter { $0.kind == .user }.compactMap(\.id)
    }

    @Test func messagesSentWhileThePilotIsBusyAreLiveQueuedUntilItsNextTurnStarts() async throws {
        let h = try await DaemonHarness.make(mode: "slow")
        let project = try h.host.database.openProject(at: h.repo.root)
        let now = Date()
        let chat = try h.host.database.insert(Chat(
            projectId: project.id!, title: "Queue", body: "", source: .chat, status: .incoming, kind: .task, createdAt: now, updatedAt: now
        ))
        try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "hello"))
        let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
        let session = try #require(h.host.runtime.session(for: owner))
        try await waitUntil { session.transcript.activeTool?.name == "Bash" }
        #expect(h.host.live.agent(owner.id).queuedMessageIds.isEmpty)

        try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "second"))
        try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "third"))
        let queued = Array(try userMessageIds(h, chat: chat).suffix(2))
        #expect(queued.count == 2)
        #expect(session.queuedMessageIds == queued)
        try await waitUntil { h.host.live.agent(owner.id).queuedMessageIds == queued }

        try setMode(h, "normal")
        session.pause()
        try await waitUntil { session.agent.status == .paused }
        session.resume()
        try await waitUntil(timeout: .seconds(10)) { session.queuedMessageIds.isEmpty }
        try await waitUntil { h.host.live.agent(owner.id).queuedMessageIds.isEmpty }
        await h.cleanUp()
    }

    @Test func aMessageSentToAnIdlePilotIsNeverQueued() async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        let project = try h.host.database.openProject(at: h.repo.root)
        let chat = try h.host.database.startNewMainChat(projectId: project.id!, reusingEmpty: true, now: .now)
        try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "hello"))
        let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
        let session = try #require(h.host.runtime.session(for: owner))

        #expect(session.queuedMessageIds.isEmpty)
        try await waitUntil { session.agent.status == .idle }
        #expect(h.host.live.agent(owner.id).queuedMessageIds.isEmpty)
        await h.cleanUp()
    }
}
