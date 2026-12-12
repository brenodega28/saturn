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
        case taskApproval(taskId: Int64, runId: Int64, stepId: Int64)
        case taskGate(taskId: Int64, runId: Int64, stepId: Int64)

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
            case .taskApproval(_, let runId, let stepId): "task-approval-\(runId)-\(stepId)"
            case .taskGate(_, let runId, let stepId): "task-gate-\(runId)-\(stepId)"
            }
        }

        public var isLive: Bool {
            switch self {
            case .openQuestion, .hold: true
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
        activity: [TaskActivityLine] = []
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
                if task.isMainChat, let card = Self.taskCard(after: message) { add(message.createdAt, card) }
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

        if task.isTask {
            for line in activity { add(line.startedAt, .activity(line)) }
        }

        var items = dated.sorted { ($0.date, $0.order) < ($1.date, $1.order) }.map(\.item)
        items += questions.filter { $0.status == .open }.sorted { $0.createdAt < $1.createdAt }.map(Item.openQuestion)
        items += runs.filter { run in
            guard run.isActive, let id = run.id else { return false }
            return heldRunIDs.contains(id) || Self.isDeliveringApproval(run, timeline: timelines[id])
        }.map(Item.hold)
        items += notices.filter { $0.status == .open }.sorted { $0.createdAt < $1.createdAt }.map(Item.notice)
        self.items = items
    }

    public static func isDeliveringApproval(_ run: Run, timeline: RunTimeline?) -> Bool {
        let finishing = run.status == .queuedToMerge || (run.status == .running && DeliveryPipeline.isMerge(run.currentStep))
        return finishing && timeline?.approvedEntry != nil
    }

    static func taskCard(after message: ChatMessage) -> Item? {
        guard message.kind == .note, let title = message.title.flatMap(TaskReport.Title.parse) else { return nil }
        if let approval = title.approval { return .taskApproval(taskId: title.taskId, runId: approval.runId, stepId: approval.stepId) }
        if let gate = title.gate { return .taskGate(taskId: title.taskId, runId: gate.runId, stepId: gate.stepId) }
        return nil
    }
}
