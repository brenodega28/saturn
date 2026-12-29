import Foundation
import SaturnCore
import Testing

@testable import Saturn

struct MajorTaskRollupTests {
    @Test func waitingOnYouWinsOverEverything() {
        #expect(MajorTaskRollup.combinedStatus(of: [.done, .running, .failed, .waitingOnYou, .incoming]) == .waitingOnYou)
    }

    @Test func priorityRunsFailedRunningIncomingDone() {
        #expect(MajorTaskRollup.combinedStatus(of: [.done, .running, .failed]) == .failed)
        #expect(MajorTaskRollup.combinedStatus(of: [.done, .incoming, .running]) == .running)
        #expect(MajorTaskRollup.combinedStatus(of: [.done, .incoming]) == .incoming)
        #expect(MajorTaskRollup.combinedStatus(of: [.done, .done]) == .done)
    }

    @Test func noTasksHaveNoStatus() {
        #expect(MajorTaskRollup.combinedStatus(of: [ChatStatus]()) == nil)
        #expect(MajorTaskRollup.combinedStatus(of: [.dismissed]) == nil)
    }

    @Test func mergedMeansDoneStatusOrDoneStage() {
        #expect(MajorTaskRollup.isMerged(status: .done, stage: .building))
        #expect(MajorTaskRollup.isMerged(status: .running, stage: .done))
        #expect(!MajorTaskRollup.isMerged(status: .running, stage: .building))
    }

    @Test func groupsNestTasksAndRollUp() {
        let major = Self.summary(1, major: true, cost: 0.5)
        let merged = Self.summary(2, majorTaskId: 1, status: .done, cost: 1)
        let running = Self.summary(3, majorTaskId: 1, status: .running, cost: 2)
        let loose = Self.summary(4)
        let groups = MajorTaskGroups(open: [major, running, loose], closed: [merged])

        let group = try! #require(groups.group(for: major))
        #expect(group.tasks.map(\.chat.id) == [2, 3])
        #expect(group.mergedCount == 1)
        #expect(group.progressLabel == "1 of 2 merged")
        #expect(group.status == .running)
        #expect(group.costUSD == 3.5)
        #expect(groups.topLevel([major, running, loose]).map(\.chat.id) == [1, 4])
    }

    @Test func majorWithoutTasksStaysAPlainRow() {
        let major = Self.summary(1, major: true)
        let groups = MajorTaskGroups(open: [major], closed: [])
        #expect(groups.group(for: major) == nil)
        #expect(groups.topLevel([major]).count == 1)
    }

    static let daemon = UUID()

    static func summary(_ id: Int64, major: Bool = false, majorTaskId: Int64? = nil, status: ChatStatus = .running, cost: Double = 0) -> ChatSummary {
        let date = Date()
        var chat = Chat(id: id, projectId: 1, title: "Task \(id)", body: "", source: .chat, status: status, kind: .task, createdAt: date, updatedAt: date)
        chat.isMajorTask = major
        chat.majorTaskId = majorTaskId
        let project = Project(id: 1, name: "p", path: "/p", host: nil, isOpen: true, createdAt: date, lastOpenedAt: date)
        return ChatSummary(daemon: daemon, chat: chat, project: project, stage: status == .done ? .done : .building, lastActivity: date, workers: [], isUnread: false, costUSD: cost)
    }
}
