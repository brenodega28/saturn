import SaturnCore
import Foundation
import Testing
@testable import Saturn

struct ProjectMergeTests {
    static let local = UUID()
    static let server = UUID()

    static func summary(_ id: Int64, daemon: DaemonID = local, project: Int64 = 1, stage: ChatStage, queue: (MergeQueueState, Int)? = nil) -> ChatSummary {
        let date = Date(timeIntervalSince1970: 1_000 - Double(id))
        let chat = Chat(id: id, projectId: project, title: "Task \(id)", body: "", source: .chat, status: .running, kind: .task, createdAt: date, updatedAt: date)
        let item = Project(id: project, name: "p\(project)", path: "/p\(project)", host: nil, isOpen: true, createdAt: date, lastOpenedAt: date)
        var summary = ChatSummary(daemon: daemon, chat: chat, project: item, stage: stage, lastActivity: date, workers: [], isUnread: false, costUSD: 0)
        summary.queueEntry = queue.map {
            MergeQueueEntry(id: id, projectId: project, taskId: id, runId: id, ownerChatId: nil, title: "Task \(id)", state: $0.0, position: $0.1)
        }
        return summary
    }

    static func key(_ summary: ChatSummary) -> String {
        ProjectFilterKey.make(daemon: summary.daemon, projectID: summary.project.id)
    }

    @Test func queueIsOrderedByPositionWithItsState() {
        let open = [
            Self.summary(1, stage: .queuedToMerge, queue: (.queued, 3)),
            Self.summary(2, stage: .queuedToMerge, queue: (.merging, 1)),
            Self.summary(3, stage: .queuedToMerge, queue: (.conflict, 2)),
        ]
        let split = ProjectMerge.split(open, key: Self.key)
        let merge = split.byProject[Self.key(open[0])]
        #expect(merge?.queued.map(\.chat.id) == [2, 3, 1])
        #expect(merge?.queued.compactMap { $0.queueEntry?.state } == [.merging, .conflict, .queued])
    }

    @Test func readyTasksGoToTheirProjectAndOtherTasksStayInTheRest() {
        let open = [
            Self.summary(1, stage: .readyToMerge),
            Self.summary(2, stage: .building),
            Self.summary(3, stage: .queuedToMerge, queue: (.queued, 1)),
        ]
        let split = ProjectMerge.split(open, key: Self.key)
        let merge = split.byProject[Self.key(open[0])]
        #expect(merge?.ready.map(\.chat.id) == [1])
        #expect(merge?.queued.map(\.chat.id) == [3])
        #expect(split.rest.map(\.chat.id) == [2])
    }

    @Test func splitsByProjectAndMachine() {
        let open = [
            Self.summary(1, daemon: Self.local, project: 1, stage: .queuedToMerge, queue: (.queued, 1)),
            Self.summary(2, daemon: Self.server, project: 1, stage: .queuedToMerge, queue: (.queued, 1)),
            Self.summary(3, daemon: Self.local, project: 2, stage: .readyToMerge),
        ]
        let byProject = ProjectMerge.split(open, key: Self.key).byProject
        #expect(byProject.count == 3)
        #expect(byProject[Self.key(open[0])]?.queued.map(\.chat.id) == [1])
        #expect(byProject[Self.key(open[1])]?.queued.map(\.chat.id) == [2])
        #expect(byProject[Self.key(open[2])]?.ready.map(\.chat.id) == [3])
    }

    @Test func everyTaskAppearsExactlyOnce() {
        let open = [
            Self.summary(1, stage: .queuedToMerge, queue: (.held, 1)),
            Self.summary(2, stage: .readyToMerge),
            Self.summary(3, stage: .needsYou),
            Self.summary(4, project: 2, stage: .idle),
        ]
        let split = ProjectMerge.split(open, key: Self.key)
        let placed = split.byProject.values.flatMap { $0.queued + $0.ready } + split.rest
        #expect(placed.map(\.id).sorted() == open.map(\.id).sorted())
    }

    @Test func badgeCountIsTheQueuedCount() {
        let open = [
            Self.summary(1, stage: .queuedToMerge, queue: (.queued, 1)),
            Self.summary(2, stage: .queuedToMerge, queue: (.failed, 2)),
            Self.summary(3, stage: .readyToMerge),
            Self.summary(4, project: 2, stage: .building),
        ]
        let byProject = ProjectMerge.split(open, key: Self.key).byProject
        #expect(byProject[Self.key(open[0])]?.queued.count == 2)
        #expect(byProject[Self.key(open[3])] == nil)
    }

    @Test func queuedProjectRanksAsActive() {
        #expect(ProjectMerge.rank(2, queuedCount: 1) == 1)
        #expect(ProjectMerge.rank(0, queuedCount: 1) == 0)
        #expect(ProjectMerge.rank(2, queuedCount: 0) == 2)
    }

    @Test func rankSortIsStable() {
        let items = [("idle", 2), ("queued", 1), ("needs", 0), ("idle2", 2), ("running", 1)]
        #expect(ProjectMerge.sortedByRank(items, rank: \.1).map(\.0) == ["needs", "queued", "running", "idle", "idle2"])
    }
}
