import Foundation

public enum ChatGroup: String, CaseIterable, Sendable {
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
        case .idle: .notStarted
        case .finished: .finished
        case .done, .dropped: nil
        }
    }

    public static func groupedTasks<Item>(_ items: [Item], chat: (Item) -> Chat, stage: (Item) -> ChatStage, lastActivity: (Item) -> Date) -> [ChatGroup: [Item]] {
        grouped(sidebarRows(items, chat: chat), stage: stage, lastActivity: lastActivity)
    }

    public static func sidebarRows<Item>(_ items: [Item], chat: (Item) -> Chat) -> [Item] {
        items.filter { chat($0).isTask }
    }

    public static func grouped<Item>(_ items: [Item], stage: (Item) -> ChatStage, lastActivity: (Item) -> Date) -> [ChatGroup: [Item]] {
        let sorted = items.enumerated().sorted { lhs, rhs in
            let (left, right) = (stage(lhs.element), stage(rhs.element))
            if left.groupRank != right.groupRank { return left.groupRank < right.groupRank }
            let (leftDate, rightDate) = (lastActivity(lhs.element), lastActivity(rhs.element))
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.offset < rhs.offset
        }
        var groups: [ChatGroup: [Item]] = [:]
        for entry in sorted {
            guard let group = of(stage(entry.element)) else { continue }
            groups[group, default: []].append(entry.element)
        }
        return groups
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
        case .idle: 5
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
