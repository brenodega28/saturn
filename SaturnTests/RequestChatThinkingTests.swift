import Foundation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct RequestChatThinkingTests {
    private func line(agent: Int64, running: Bool) -> RequestThread.Item {
        .activity(TaskActivityLine(
            id: "line-\(agent)", agentId: agent, agentName: "Commander", role: "commander",
            startedAt: .now, updatedAt: .now, isRunning: running, failureCount: 0, actions: [], tools: []
        ))
    }

    @Test func runningLineForOwnerHidesRow() {
        #expect(RequestChat.ownerActivityRunning(items: [line(agent: 7, running: true)], ownerId: 7))
    }

    @Test func otherAgentFinishedOrMissingLineKeepsRow() {
        #expect(!RequestChat.ownerActivityRunning(items: [line(agent: 8, running: true)], ownerId: 7))
        #expect(!RequestChat.ownerActivityRunning(items: [line(agent: 7, running: false)], ownerId: 7))
        #expect(!RequestChat.ownerActivityRunning(items: [], ownerId: 7))
        #expect(!RequestChat.ownerActivityRunning(items: [line(agent: 7, running: true)], ownerId: nil))
    }
}
