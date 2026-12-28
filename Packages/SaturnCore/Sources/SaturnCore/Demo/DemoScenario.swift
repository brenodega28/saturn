#if DEBUG
import Foundation

public enum DemoStep: Hashable, Sendable {
    case createRepo
    case addProject
    case typePrompt
    case awaitSpec
    case showSpec
    case approveSpec
    case followTask
    case answerCards
    case approveFinal
    case awaitMerge
    case done
    case failed(String)

    public var title: String {
        switch self {
        case .createRepo: "Create the demo repository"
        case .addProject: "Add the project"
        case .typePrompt: "Type the prompt"
        case .awaitSpec: "Wait for the spec"
        case .showSpec: "Show the spec"
        case .approveSpec: "Approve the spec"
        case .followTask: "Follow the task"
        case .answerCards: "Answer the task’s cards"
        case .approveFinal: "Approve the final step"
        case .awaitMerge: "Wait for the merge"
        case .done: "Done"
        case .failed(let reason): reason
        }
    }

    public var isFinished: Bool {
        switch self {
        case .done, .failed: true
        default: false
        }
    }
}

public struct DemoScenario: Sendable {
    public static let answerRetryInterval: Duration = .seconds(30)

    public private(set) var step: DemoStep = .createRepo
    public let script: Settings
    private var hasRequestedProject = false
    private var hasTypedPrompt = false
    private var specShownAt: Duration?
    private var answeredAt: [DemoCard: Duration] = [:]

    public struct Settings: Sendable, Hashable {
        public var prompt: String
        public var typingDelay: Duration
        public var specDwell: Duration
        public var timeout: Duration
        public var pollInterval: Duration

        public init(
            prompt: String = DemoScript.prompt, typingDelay: Duration = DemoScript.typingDelayPerCharacter, specDwell: Duration = DemoScript.specDwell,
            timeout: Duration = DemoScript.defaultTimeout, pollInterval: Duration = DemoScript.pollInterval
        ) {
            self.prompt = prompt
            self.typingDelay = typingDelay
            self.specDwell = max(specDwell, DemoScript.minimumSpecDwell)
            self.timeout = timeout
            self.pollInterval = pollInterval
        }
    }

    public init(script: Settings = Settings()) {
        self.script = script
    }

    public mutating func next(for state: DemoObservation) -> DemoAction {
        if case .failed(let reason) = step { return .fail(reason) }
        if step == .done { return .finish }
        if state.elapsed >= script.timeout {
            return fail("Timed out after \(Self.minutes(script.timeout)) min while trying to \(step.title.lowercased())")
        }
        switch step {
        case .createRepo:
            step = .addProject
            return .createRepo
        case .addProject:
            return addProject(state)
        case .typePrompt:
            return typePrompt(state)
        case .awaitSpec:
            return awaitSpec(state)
        case .showSpec:
            return showSpec(state)
        case .approveSpec:
            return approveSpec(state)
        case .followTask:
            return followTask(state)
        case .answerCards, .approveFinal, .awaitMerge:
            return driveTask(state)
        case .done, .failed:
            return .finish
        }
    }

    public mutating func fail(_ reason: String) -> DemoAction {
        step = .failed(reason)
        return .fail(reason)
    }

    private mutating func addProject(_ state: DemoObservation) -> DemoAction {
        guard let projectID = state.projectID else {
            if hasRequestedProject { return .wait(script.pollInterval) }
            hasRequestedProject = true
            return .addProject
        }
        step = .typePrompt
        return .navigate(.commander(projectID: projectID))
    }

    private mutating func typePrompt(_ state: DemoObservation) -> DemoAction {
        if let action = answer(state.cards.filter { !$0.isFinalApproval }, at: state.elapsed) { return action }
        guard state.commanderChatID != nil, !state.commanderBusy else { return .wait(script.pollInterval) }
        if hasTypedPrompt {
            step = .awaitSpec
            return .send(script.prompt)
        }
        hasTypedPrompt = true
        return .type(script.prompt, perCharacter: script.typingDelay)
    }

    private mutating func awaitSpec(_ state: DemoObservation) -> DemoAction {
        if let spec = state.spec {
            step = .showSpec
            specShownAt = nil
            return .navigate(.spec(chatID: spec.chatID, draftID: spec.draftID))
        }
        if state.taskID != nil {
            step = .followTask
            return .wait(script.pollInterval)
        }
        return answer(state.cards, at: state.elapsed) ?? .wait(script.pollInterval)
    }

    private mutating func showSpec(_ state: DemoObservation) -> DemoAction {
        guard let shownAt = specShownAt else {
            specShownAt = state.elapsed
            return .wait(script.specDwell)
        }
        let remaining = script.specDwell - (state.elapsed - shownAt)
        guard remaining <= .zero else { return .wait(remaining) }
        step = .approveSpec
        return state.projectID.map { .navigate(.commander(projectID: $0)) } ?? .wait(script.pollInterval)
    }

    private mutating func approveSpec(_ state: DemoObservation) -> DemoAction {
        guard let spec = state.spec else {
            if state.taskID != nil {
                step = .followTask
                return .wait(script.pollInterval)
            }
            return fail("The spec card disappeared before it could be approved")
        }
        step = .followTask
        return .approve(.spec(chatID: spec.chatID, draftID: spec.draftID))
    }

    private mutating func followTask(_ state: DemoObservation) -> DemoAction {
        guard let taskID = state.taskID else {
            return answer(state.cards, at: state.elapsed) ?? .wait(script.pollInterval)
        }
        step = .answerCards
        return .navigate(.task(chatID: taskID))
    }

    private mutating func driveTask(_ state: DemoObservation) -> DemoAction {
        if state.isMerged {
            step = .done
            return .finish
        }
        if let failure = state.failure { return fail("Failed to \(step.title.lowercased()): \(failure)") }
        let final = state.cards.first(where: \.isFinalApproval)
        if let final, !answeredRecently(final, at: state.elapsed) {
            step = .approveFinal
            answeredAt[final] = state.elapsed
            return .approve(final)
        }
        if step == .approveFinal, final == nil { step = .awaitMerge }
        return answer(state.cards.filter { !$0.isFinalApproval }, at: state.elapsed) ?? .wait(script.pollInterval)
    }

    private mutating func answer(_ cards: [DemoCard], at elapsed: Duration) -> DemoAction? {
        guard let card = cards.first(where: { !answeredRecently($0, at: elapsed) }) else { return nil }
        answeredAt[card] = elapsed
        if case .question(let requestID, let reply) = card { return .answer(requestID: requestID, reply: reply) }
        return .approve(card)
    }

    private func answeredRecently(_ card: DemoCard, at elapsed: Duration) -> Bool {
        answeredAt[card].map { elapsed - $0 < Self.answerRetryInterval } ?? false
    }

    private static func minutes(_ duration: Duration) -> Int {
        Int(duration.components.seconds / 60)
    }
}
#endif
