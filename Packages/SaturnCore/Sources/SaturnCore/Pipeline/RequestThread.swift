import Foundation

public struct RequestThread: Sendable, Hashable {
    public enum Item: Sendable, Hashable, Identifiable {
        case request(Chat)
        case message(ChatMessage)
        case runStarted(Run)
        case step(Run, RunTimeline.Entry)
        case answeredQuestion(ChatRequest)
        case runEnded(Run)
        case openQuestion(ChatRequest)
        case hold(Run)
        case notice(ChatRequest)
        case activity(TaskActivityLine)
        indirect case taskCard(task: Chat, item: Item)

        public var id: String {
            switch self {
            case .request(let task): "request-\(task.id ?? 0)"
            case .message(let message): "message-\(message.id ?? 0)"
            case .runStarted(let run): "run-\(run.id ?? 0)"
            case .step(_, let entry): "step-\(entry.id)"
            case .answeredQuestion(let item): "answer-\(item.id ?? 0)"
            case .runEnded(let run): "end-\(run.id ?? 0)"
            case .openQuestion(let item): "question-\(item.id ?? 0)"
            case .hold(let run): "hold-\(run.id ?? 0)"
            case .notice(let request): "notice-\(request.id ?? 0)"
            case .activity(let line): line.id
            case .taskCard(let task, let item): "task-\(task.id ?? 0)-\(item.id)"
            }
        }

        public var isLive: Bool {
            switch self {
            case .openQuestion, .hold, .taskCard: true
            case .notice(let request): request.status == .open
            default: false
            }
        }
    }

    public var items: [Item]

    public init(
        task: Chat,
        messages: [ChatMessage],
        runs: [Run],
        timelines: [Int64: RunTimeline],
        requests: [ChatRequest],
        heldRunIDs: Set<Int64>,
        activity: [TaskActivityLine] = [],
        childTasks: [ChildTaskCards] = []
    ) {
        let questions = requests.filter { $0.kind == .question }
        let holdRequestIDs = Set(timelines.values.compactMap { $0.holdItem?.id })
        let notices = requests.filter { request in
            request.kind != .question && request.kind != .permission && !holdRequestIDs.contains(request.id ?? -1)
        }
        var dated: [(date: Date, order: Int, item: Item)] = []
        func add(_ date: Date, _ item: Item) { dated.append((date, dated.count, item)) }
        func addUncleared(_ date: Date, _ item: Item) {
            if let cleared = task.lastClearedAt, date <= cleared { return }
            add(date, item)
        }

        if !task.isOnboarding, !task.isTask, !(task.isMainChat && task.body.isEmpty), !messages.contains(where: { $0.kind == .user }) {
            addUncleared(task.createdAt, .request(task))
        }
        var cardsAwaitingReply: [ChatMessage] = []
        func addCardsAwaitingReply(at date: Date? = nil) {
            for card in cardsAwaitingReply { add(date ?? card.createdAt, .message(card)) }
            cardsAwaitingReply = []
        }
        for message in messages {
            switch message.kind {
            case .proposal, .specDraft:
                cardsAwaitingReply.append(message)
            case .agent:
                add(message.createdAt, .message(message))
                addCardsAwaitingReply(at: message.createdAt)
            case .permission:
                continue
            default:
                addCardsAwaitingReply()
                add(message.createdAt, .message(message))
            }
        }
        addCardsAwaitingReply()
        for run in runs {
            if !run.isActive, let cleared = task.lastClearedAt, (run.endedAt ?? run.startedAt) <= cleared { continue }
            add(run.startedAt, .runStarted(run))
            for entry in timelines[run.id ?? -1]?.entries ?? [] where entry.status != .running && entry.status != .waitingOnYou {
                add(entry.endedAt ?? entry.startedAt, .step(run, entry))
            }
            if !run.isActive, let ended = run.endedAt {
                add(ended, .runEnded(run))
            }
        }
        for question in questions where question.status != .open {
            addUncleared(question.resolvedAt ?? question.createdAt, .answeredQuestion(question))
        }
        for notice in notices where notice.status != .open {
            addUncleared(notice.createdAt, .notice(notice))
        }

        for line in activity where !line.isRunning {
            addUncleared(line.startedAt, .activity(line))
        }

        var items = dated.sorted { ($0.date, $0.order) < ($1.date, $1.order) }.map(\.item)
        items += activity.filter(\.isRunning).sorted { $0.startedAt < $1.startedAt }.map(Item.activity)
        items += questions.filter { $0.status == .open }.sorted { $0.createdAt < $1.createdAt }.map(Item.openQuestion)
        items += runs.filter { run in
            guard run.isActive, let id = run.id else { return false }
            return heldRunIDs.contains(id) || Self.isDeliveringApproval(run, timeline: timelines[id])
        }.map(Item.hold)
        items += notices.filter { $0.status == .open }.sorted { $0.createdAt < $1.createdAt }.map(Item.notice)
        items += ChildTaskCards.ordered(childTasks).flatMap { group in group.items.map { Item.taskCard(task: group.task, item: $0) } }
        self.items = items
    }

    public static func isDeliveringApproval(_ run: Run, timeline: RunTimeline?) -> Bool {
        let finishing = run.status == .queuedToMerge || (run.status == .running && DeliveryPipeline.isMerge(run.currentStep))
        return finishing && timeline?.approvedEntry != nil
    }
}
