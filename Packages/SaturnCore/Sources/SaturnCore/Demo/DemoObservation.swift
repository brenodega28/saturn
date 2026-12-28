#if DEBUG
import Foundation

public struct DemoSpecCard: Hashable, Sendable {
    public var chatID: Int64
    public var draftID: String?

    public init(chatID: Int64, draftID: String?) {
        self.chatID = chatID
        self.draftID = draftID
    }
}

public struct DemoObservation: Hashable, Sendable {
    public var elapsed: Duration
    public var projectID: Int64?
    public var commanderChatID: Int64?
    public var commanderBusy = false
    public var spec: DemoSpecCard?
    public var taskID: Int64?
    public var runStatus: RunStatus?
    public var runError: String?
    public var mergeState: MergeQueueState?
    public var cards: [DemoCard] = []

    public init(
        elapsed: Duration, projectID: Int64? = nil, commanderChatID: Int64? = nil, commanderBusy: Bool = false, spec: DemoSpecCard? = nil,
        taskID: Int64? = nil, runStatus: RunStatus? = nil, runError: String? = nil, mergeState: MergeQueueState? = nil, cards: [DemoCard] = []
    ) {
        self.elapsed = elapsed
        self.projectID = projectID
        self.commanderChatID = commanderChatID
        self.commanderBusy = commanderBusy
        self.spec = spec
        self.taskID = taskID
        self.runStatus = runStatus
        self.runError = runError
        self.mergeState = mergeState
        self.cards = cards
    }

    public var isMerged: Bool {
        mergeState == .merged || runStatus == .succeeded
    }

    public var failure: String? {
        switch (runStatus, mergeState) {
        case (.failed?, _): "the run failed\(runError.map { ": \($0)" } ?? "")"
        case (.cancelled?, _): "the run was cancelled"
        case (_, .failed?): "the merge failed\(runError.map { ": \($0)" } ?? "")"
        case (_, .removed?): "the task was removed from the merge queue"
        default: nil
        }
    }
}

extension DemoObservation {
    public init(
        elapsed: Duration, projectID: Int64?, commanderChat: Chat?, commanderBusy: Bool, commanderMessages: [ChatMessage],
        task: Chat?, taskMessages: [ChatMessage], run: Run?, requests: [ChatRequest], holds: [Int64: RunHold], mergeQueue: [MergeQueueEntry]
    ) {
        let chatIDs = Set([commanderChat?.id, task?.id].compactMap { $0 })
        let messages = commanderMessages + taskMessages
        self.init(
            elapsed: elapsed,
            projectID: projectID,
            commanderChatID: commanderChat?.id,
            commanderBusy: commanderBusy,
            spec: commanderMessages.last { $0.kind == .specDraft && $0.status == .open }.map { DemoSpecCard(chatID: $0.taskId, draftID: $0.specDraft?.draftId) },
            taskID: task?.id,
            runStatus: run?.status,
            runError: run?.lastError,
            mergeState: task?.id.flatMap { taskID in mergeQueue.last { $0.taskId == taskID }?.state },
            cards: Self.messageCards(messages) + Self.questionCards(requests, chatIDs: chatIDs) + Self.holdCards(run.flatMap { run in run.id.flatMap { holds[$0] } }, runID: run?.id)
        )
    }

    static func messageCards(_ messages: [ChatMessage]) -> [DemoCard] {
        messages.compactMap { message in
            guard let id = message.id else { return nil }
            switch message.kind {
            case .permission where message.permissionStatus == .pending: return .permission(messageID: id)
            case .setupProposal where message.status == .open: return .setupProposal(messageID: id)
            case .proposal where message.status == .open: return .runProposal(messageID: id)
            default: return nil
            }
        }
    }

    static func questionCards(_ requests: [ChatRequest], chatIDs: Set<Int64>) -> [DemoCard] {
        requests.compactMap { request in
            guard let id = request.id, request.kind == .question, request.status == .open,
                  request.taskId.map(chatIDs.contains) == true else { return nil }
            return .question(requestID: id, reply: DemoAnswer.reply(to: QuestionForm(item: request)))
        }
    }

    static func holdCards(_ hold: RunHold?, runID: Int64?) -> [DemoCard] {
        guard let hold, let runID, !hold.isPilotFixing else { return [] }
        let key = hold.requestId ?? hold.runStepId
        if DeliveryPipeline.isMerge(hold.stepId), hold.reason == .stepFailed || hold.reason == .timedOut { return [.finalApproval(runID: runID, holdKey: key)] }
        switch hold.reason {
        case .approval: return [.finalApproval(runID: runID, holdKey: key)]
        case .gates: return [.gate(runID: runID, holdKey: key)]
        case .loopLimit: return [.loopLimit(runID: runID, holdKey: key)]
        case .stepFailed, .timedOut: return [.failedStep(runID: runID, holdKey: key)]
        case .planLimit: return []
        }
    }
}

public enum DemoAnswer {
    static let preferredMarkers = ["recommend", "default", "approve", "yes"]

    public static func reply(to form: QuestionForm) -> String {
        form.reply(form.questions.map { option(from: $0.options) ?? QuestionForm.skippedAnswer })
    }

    static func option(from options: [String]) -> String? {
        options.first { option in preferredMarkers.contains { option.localizedCaseInsensitiveContains($0) } } ?? options.first
    }
}
#endif
