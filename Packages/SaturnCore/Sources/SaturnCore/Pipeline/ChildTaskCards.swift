import Foundation

public struct ChildTaskCards: Sendable, Hashable {
    public var task: Chat
    public var items: [RequestThread.Item]
    public var raisedAt: Date

    public init(task: Chat, items: [RequestThread.Item], raisedAt: Date? = nil) {
        self.task = task
        self.items = items
        self.raisedAt = raisedAt ?? items.compactMap(\.raisedAt).min() ?? task.createdAt
    }

    public static func of(
        _ task: Chat,
        ownerChatId: Int64,
        messages: [ChatMessage],
        runs: [Run],
        timelines: [Int64: RunTimeline],
        requests: [ChatRequest],
        heldRunIDs: Set<Int64>,
        ownedMajorTaskIds: Set<Int64> = []
    ) -> ChildTaskCards? {
        let owned = task.parentChatId == ownerChatId || task.majorTaskId.map(ownedMajorTaskIds.contains) == true
        guard task.isTask, !task.isClosed, owned else { return nil }
        let thread = RequestThread(task: task, messages: [], runs: runs, timelines: timelines, requests: requests, heldRunIDs: heldRunIDs)
        let permissions = messages
            .filter { $0.kind == .permission && ($0.permissionStatus ?? .pending) == .pending }
            .sorted { $0.createdAt < $1.createdAt }
            .map(RequestThread.Item.message)
        let items = permissions + thread.items.filter(\.isLive)
        guard !items.isEmpty else { return nil }
        let dates = items.compactMap { item in
            if case .hold(let run) = item { return holdRaisedAt(run, timeline: run.id.flatMap { timelines[$0] }) }
            return item.raisedAt
        }
        return ChildTaskCards(task: task, items: items, raisedAt: dates.min())
    }

    static func ordered(_ groups: [ChildTaskCards]) -> [ChildTaskCards] {
        groups.filter { !$0.items.isEmpty }.sorted { ($0.raisedAt, $0.task.id ?? 0) < ($1.raisedAt, $1.task.id ?? 0) }
    }

    static func holdRaisedAt(_ run: Run, timeline: RunTimeline?) -> Date {
        timeline?.holdItem?.createdAt
            ?? timeline?.entries.last(where: { $0.status == .waitingOnYou })?.startedAt
            ?? timeline?.approvedEntry?.endedAt
            ?? run.startedAt
    }
}

extension RequestThread.Item {
    var raisedAt: Date? {
        switch self {
        case .openQuestion(let request), .notice(let request): request.createdAt
        case .message(let message): message.createdAt
        case .hold(let run): run.startedAt
        case .taskCard(_, let item): item.raisedAt
        default: nil
        }
    }
}

extension AppDatabase {
    public func childTaskCards(ownerChatId: Int64) -> [ChildTaskCards] {
        let children = (try? tasks(parentChatId: ownerChatId)) ?? []
        let majorIds = Set(children.filter(\.isMajorTask).compactMap(\.id))
        let childIds = Set(children.compactMap(\.id))
        let members = majorIds.sorted().flatMap { (try? tasks(majorTaskId: $0)) ?? [] }.filter { !childIds.contains($0.id ?? -1) }
        return (children + members).compactMap { task in
            guard let id = task.id, !task.isClosed else { return nil }
            let runs = (try? runs(taskId: id)) ?? []
            return ChildTaskCards.of(
                task, ownerChatId: ownerChatId, messages: (try? chatMessages(taskId: id)) ?? [], runs: runs,
                timelines: runTimelines(runs), requests: (try? chatRequests(taskId: id)) ?? [], heldRunIDs: heldRunIDs(runs),
                ownedMajorTaskIds: majorIds
            )
        }
    }

    public func runTimelines(_ runs: [Run]) -> [Int64: RunTimeline] {
        var timelines: [Int64: RunTimeline] = [:]
        for run in runs {
            if let id = run.id, let timeline = try? timeline(for: run, pipeline: pipeline(for: run)) { timelines[id] = timeline }
        }
        return timelines
    }

    public func heldRunIDs(_ runs: [Run]) -> Set<Int64> {
        let holding: Set<RunStatus> = [.waitingOnYou, .running, .paused, .pending, .interrupted]
        return Set(runs.filter { holding.contains($0.status) }.compactMap { run in
            guard let id = run.id, let hold = (try? engineState(runId: id))?.hold, !hold.isPilotFixing else { return nil }
            return id
        })
    }
}
