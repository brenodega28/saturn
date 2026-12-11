import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct ActivityLiveRowTests {
    private func tool(_ id: String, _ name: String, _ target: String, finished: Bool) -> ActivityToolCall {
        ActivityToolCall(id: id, name: name, target: target, isError: false, isFinished: finished, actionKeys: [])
    }

    private func line(running: Bool = true, _ tools: [ActivityToolCall]) -> TaskActivityLine {
        TaskActivityLine(
            id: "l", agentId: 1, agentName: "Builder", role: "builder", startedAt: .now, updatedAt: .now,
            isRunning: running, failureCount: 0, actions: [], tools: tools
        )
    }

    @Test func unfinishedToolTargetIsTheLabel() {
        #expect(line([tool("1", "Bash", " sleep 30 ", finished: false)]).liveLabel == "sleep 30")
    }

    @Test func emptyTargetFallsBackToName() {
        #expect(line([tool("1", "Bash", "  ", finished: false)]).liveLabel == "Bash")
    }

    @Test func noUnfinishedToolIsWorking() {
        #expect(line([tool("1", "Read", "a.md", finished: true)]).liveLabel == "Working…")
        #expect(line([]).liveLabel == "Working…")
    }

    @Test func notRunningHasNoLabel() {
        #expect(line(running: false, [tool("1", "Bash", "ls", finished: false)]).liveLabel == nil)
    }

    @Test func lastUnfinishedToolWins() {
        let tools = [
            tool("1", "Bash", "first", finished: false),
            tool("2", "Bash", "second", finished: false),
            tool("3", "Read", "done.md", finished: true),
        ]
        #expect(line(tools).liveLabel == "second")
    }
}
