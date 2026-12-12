import Foundation
import Testing
@testable import SaturnCore

@Suite struct TaskDurationTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func chat(finished: Double? = nil, closed: Double? = nil) -> Chat {
        var chat = Chat(projectId: 1, title: "Refunds", body: "", source: .chat, status: .running, createdAt: start, updatedAt: start)
        chat.finishedAt = finished.map { start.addingTimeInterval($0) }
        chat.closedAt = closed.map { start.addingTimeInterval($0) }
        return chat
    }

    @Test func endIsNilWhileOpen() {
        #expect(TaskDuration.end(of: chat()) == nil)
    }

    @Test func endUsesWhicheverIsSet() {
        #expect(TaskDuration.end(of: chat(finished: 100)) == start.addingTimeInterval(100))
        #expect(TaskDuration.end(of: chat(closed: 200)) == start.addingTimeInterval(200))
    }

    @Test func endTakesTheEarlierOfBoth() {
        #expect(TaskDuration.end(of: chat(finished: 300, closed: 200)) == start.addingTimeInterval(200))
        #expect(TaskDuration.end(of: chat(finished: 100, closed: 200)) == start.addingTimeInterval(100))
    }

    @Test func openTaskRunsUntilNow() {
        #expect(TaskDuration.interval(of: chat(), now: start.addingTimeInterval(500)) == 500)
    }

    @Test func endedTaskIgnoresNow() {
        #expect(TaskDuration.interval(of: chat(finished: 100), now: start.addingTimeInterval(500)) == 100)
    }

    @Test func intervalNeverGoesNegative() {
        #expect(TaskDuration.interval(of: chat(), now: start.addingTimeInterval(-50)) == 0)
    }

    @Test(arguments: [
        (0.0, "<1m"), (59, "<1m"), (60, "1m"), (3599, "59m"), (3600, "1h"), (4320, "1h 12m"),
        (86399, "23h 59m"), (86400, "1d"), (97200, "1d 3h"), (183600, "2d 3h"),
    ])
    func labelBoundaries(interval: Double, expected: String) {
        #expect(TaskDuration.label(interval) == expected)
    }
}
