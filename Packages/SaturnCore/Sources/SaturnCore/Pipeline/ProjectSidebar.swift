import Foundation

public enum ProjectSidebar {
    public static let needsYouOnlyKey = "sidebar.needsYouOnly"

    public static func openKey(daemonId: String, projectId: Int64) -> String {
        "sidebar.projectOpen.\(daemonId)-\(projectId)"
    }

    public static func opensByDefault(attention: Bool, running: Bool) -> Bool {
        attention || running
    }

    public static func ordered<Item>(
        _ items: [Item], attention: (Item) -> Bool, lastActivity: (Item) -> Date, name: (Item) -> String
    ) -> [Item] {
        items.enumerated()
            .map { (offset: $0.offset, item: $0.element, attention: attention($0.element), date: lastActivity($0.element), name: name($0.element)) }
            .sorted { lhs, rhs in
                if lhs.attention != rhs.attention { return lhs.attention }
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.offset < rhs.offset
            }
            .map(\.item)
    }

    public struct ProjectEntry<ProjectID: Hashable, Item> {
        public let projectId: ProjectID
        public let needsYouCount: Int
        public let runningCount: Int
        public let rank: Int
        public let lastActivity: Date
        public let chats: [Item]

        public init(projectId: ProjectID, needsYouCount: Int, runningCount: Int, rank: Int, lastActivity: Date, chats: [Item]) {
            self.projectId = projectId
            self.needsYouCount = needsYouCount
            self.runningCount = runningCount
            self.rank = rank
            self.lastActivity = lastActivity
            self.chats = chats
        }
    }

    public struct Result<ProjectID: Hashable, Item> {
        public let projects: [ProjectEntry<ProjectID, Item>]
        public let needsYouTotal: Int
    }

    static let activeOrder: [ChatStage] = [.needsYou, .stuck, .building, .inReview, .queuedToMerge, .idle, .waiting]

    public static func isActive(_ stage: ChatStage) -> Bool {
        activeOrder.contains(stage)
    }

    public static func sections<Project, Item, ProjectID: Hashable>(
        projects: [Project], chats: [Item], needsYouOnly: Bool, projectLastActivity: (Project) -> Date,
        projectId: (Project) -> ProjectID, name: (Project) -> String, chatProject: (Item) -> ProjectID,
        chat: (Item) -> Chat, stage: (Item) -> ChatStage, lastActivity: (Item) -> Date
    ) -> Result<ProjectID, Item> {
        let byProject = Dictionary(grouping: chats, by: chatProject)
        let entries = projects.map { project in
            let id = projectId(project)
            let mine = byProject[id] ?? []
            let commander = mine.filter { chat($0).isMainChat && !chat($0).isClosed }.max { lastActivity($0) < lastActivity($1) }.map(stage)
            let active = sortedActive(mine.filter { chat($0).isTask && isActive(stage($0)) }, stage: stage, lastActivity: lastActivity)
            let needsYou = active.count { stage($0).needsAttention } + (commander?.needsAttention == true ? 1 : 0)
            let running = active.count { stage($0) == .building || stage($0) == .inReview } + (commander == .building ? 1 : 0)
            let latest = ([projectLastActivity(project)] + mine.map(lastActivity)).max() ?? .distantPast
            let entry = ProjectEntry(
                projectId: id, needsYouCount: needsYou, runningCount: running, rank: needsYou > 0 ? 0 : 1, lastActivity: latest, chats: active
            )
            return (entry: entry, name: name(project))
        }
        let sorted = ordered(entries, attention: { $0.entry.rank == 0 }, lastActivity: { $0.entry.lastActivity }, name: \.name).map(\.entry)
        let total = sorted.reduce(0) { $0 + $1.needsYouCount }
        guard needsYouOnly else { return Result(projects: sorted, needsYouTotal: total) }
        let filtered = sorted.filter { $0.needsYouCount > 0 }.map { entry in
            ProjectEntry(
                projectId: entry.projectId, needsYouCount: entry.needsYouCount, runningCount: entry.runningCount, rank: entry.rank,
                lastActivity: entry.lastActivity,
                chats: entry.chats.filter { stage($0).needsAttention }
            )
        }
        return Result(projects: filtered, needsYouTotal: total)
    }

    static func sortedActive<Item>(_ items: [Item], stage: (Item) -> ChatStage, lastActivity: (Item) -> Date) -> [Item] {
        items.enumerated().sorted { lhs, rhs in
            let (left, right) = (activeOrder.firstIndex(of: stage(lhs.element)) ?? 0, activeOrder.firstIndex(of: stage(rhs.element)) ?? 0)
            if left != right { return left < right }
            let (leftDate, rightDate) = (lastActivity(lhs.element), lastActivity(rhs.element))
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
