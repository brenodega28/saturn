import Foundation

public enum ChatGroup: String, CaseIterable, Sendable {
    case mergeQueue
    case readyToMerge
    case needsYou
    case inProgress
    case notStarted
    case finished

    public static func of(_ stage: ChatStage) -> ChatGroup? {
        switch stage {
        case .readyToMerge: .readyToMerge
        case .needsYou, .stuck: .needsYou
        case .queuedToMerge, .inReview, .building: .inProgress
        case .idle, .waiting: .notStarted
        case .finished: .finished
        case .done, .dropped: nil
        }
    }

    public static let queuedStates: Set<MergeQueueState> = [.queued, .merging, .conflict, .resolving, .held, .failed]

    public static func groupedTasks<Item>(
        _ items: [Item], chat: (Item) -> Chat, stage: (Item) -> ChatStage, lastActivity: (Item) -> Date,
        queueEntry: (Item) -> MergeQueueEntry? = { _ in nil }
    ) -> [ChatGroup: [Item]] {
        grouped(sidebarRows(items, chat: chat), stage: stage, lastActivity: lastActivity, queueEntry: queueEntry)
    }

    public static func sidebarRows<Item>(_ items: [Item], chat: (Item) -> Chat) -> [Item] {
        items.filter { chat($0).isTask }
    }

    public static func grouped<Item>(
        _ items: [Item], stage: (Item) -> ChatStage, lastActivity: (Item) -> Date, queueEntry: (Item) -> MergeQueueEntry? = { _ in nil }
    ) -> [ChatGroup: [Item]] {
        let queued = items.enumerated().compactMap { offset, item in queuedEntry(queueEntry(item)).map { (offset, item, $0) } }
            .sorted { ($0.2.position, $0.2.projectId, $0.0) < ($1.2.position, $1.2.projectId, $1.0) }
            .map(\.1)
        let sorted = items.enumerated().filter { queuedEntry(queueEntry($0.element)) == nil }.sorted { lhs, rhs in
            let (left, right) = (stage(lhs.element), stage(rhs.element))
            if left.groupRank != right.groupRank { return left.groupRank < right.groupRank }
            let (leftDate, rightDate) = (lastActivity(lhs.element), lastActivity(rhs.element))
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.offset < rhs.offset
        }
        var groups: [ChatGroup: [Item]] = queued.isEmpty ? [:] : [.mergeQueue: queued]
        for entry in sorted {
            guard let group = of(stage(entry.element)) else { continue }
            groups[group, default: []].append(entry.element)
        }
        return groups
    }

    private static func queuedEntry(_ entry: MergeQueueEntry?) -> MergeQueueEntry? {
        entry.flatMap { queuedStates.contains($0.state) ? $0 : nil }
    }
}

private extension ChatStage {
    var groupRank: Int {
        switch self {
        case .readyToMerge: 0
        case .needsYou: 1
        case .stuck: 2
        case .queuedToMerge: 3
        case .inReview: 3
        case .building: 4
        case .idle, .waiting: 5
        case .finished: 6
        case .done: 7
        case .dropped: 8
        }
    }
}

public enum ProjectFilterKey {
    public static let all = ""

    public static func make(daemon: DaemonID, projectID: Int64?) -> String {
        "\(daemon.uuidString)-\(projectID ?? -1)"
    }

    public static func resolve(_ stored: String, among open: [String]) -> String {
        open.contains(stored) ? stored : all
    }

    public static func filter<Item>(_ items: [Item], by active: String, key: (Item) -> String) -> [Item] {
        active == all ? items : items.filter { key($0) == active }
    }
}
