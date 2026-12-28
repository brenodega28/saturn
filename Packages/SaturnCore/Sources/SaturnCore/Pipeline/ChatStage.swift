import Foundation

public enum ChatStage: String, Sendable, Hashable, CaseIterable {
    case readyToMerge
    case queuedToMerge
    case needsYou
    case stuck
    case building
    case inReview
    case finished
    case done
    case dropped
    case idle
    case waiting

    public var needsAttention: Bool { self == .needsYou || self == .stuck }

    public struct Facts: Sendable, Hashable {
        public var closeReason: RequestCloseReason?
        public var isClosed: Bool
        public var isFinished: Bool
        public var latestRun: Run?
        public var currentStep: PipelineStep?
        public var hold: RunHold?
        public var openRequests: [ChatRequestKind]
        public var pendingPermissions: Int
        public var hasOpenProposal: Bool
        public var commanderIsWorking: Bool
        public var waitingOn: [String]

        public init(
            closeReason: RequestCloseReason? = nil, isClosed: Bool = false, isFinished: Bool = false, latestRun: Run? = nil, currentStep: PipelineStep? = nil,
            hold: RunHold? = nil, openRequests: [ChatRequestKind] = [], pendingPermissions: Int = 0, hasOpenProposal: Bool = false,
            commanderIsWorking: Bool = false, waitingOn: [String] = []
        ) {
            self.waitingOn = waitingOn
            self.closeReason = closeReason
            self.isClosed = isClosed
            self.isFinished = isFinished
            self.latestRun = latestRun
            self.currentStep = currentStep
            self.hold = hold
            self.openRequests = openRequests
            self.pendingPermissions = pendingPermissions
            self.hasOpenProposal = hasOpenProposal
            self.commanderIsWorking = commanderIsWorking
        }
    }

    public static func facts(
        for chat: Chat, latestRun: Run?, currentStep: PipelineStep?, hold: RunHold?, openRequests: [ChatRequestKind],
        pendingPermissions: Int, hasOpenProposal: Bool, commanderIsWorking: Bool, waitingOn: [String] = []
    ) -> Facts {
        Facts(
            closeReason: chat.closeReason, isClosed: chat.isClosed, isFinished: chat.isFinished, latestRun: latestRun, currentStep: currentStep,
            hold: hold, openRequests: openRequests, pendingPermissions: pendingPermissions, hasOpenProposal: hasOpenProposal, commanderIsWorking: commanderIsWorking,
            waitingOn: waitingOn
        )
    }

    static let stuckKinds: Set<ChatRequestKind> = [.failure, .loopLimit]
    static let stuckHolds: Set<HoldReason> = [.stepFailed, .timedOut, .loopLimit]
    static let readyToMergeKinds: Set<ChatRequestKind> = [.notice, .pinReview, .approval]

    public static func detail(_ facts: Facts) -> String? {
        if facts.isClosed { return nil }
        if let waiting = waitingDetail(facts.waitingOn) { return waiting }
        return facts.hold?.pilotFixingTitle
    }

    public static func waitingDetail(_ titles: [String]) -> String? {
        guard let first = titles.first else { return nil }
        return titles.count == 1 ? "Waiting on \(first)" : "Waiting on \(first) +\(titles.count - 1)"
    }

    public static func of(_ facts: Facts) -> ChatStage {
        if facts.isClosed { return facts.closeReason == .dropped ? .dropped : .done }
        if !facts.waitingOn.isEmpty { return .waiting }
        let hold = facts.hold.flatMap { $0.isPilotFixing ? nil : $0 }
        if let hold, stuckHolds.contains(hold.reason) { return .stuck }
        if facts.openRequests.contains(where: stuckKinds.contains) { return .stuck }
        if let run = facts.latestRun, run.status == .failed || run.status == .interrupted { return .stuck }
        if hold?.reason == .approval, isOnlyAwaitingApproval(facts) { return .readyToMerge }
        if hold != nil || facts.pendingPermissions > 0 || facts.hasOpenProposal { return .needsYou }
        if facts.openRequests.contains(where: { $0 != .notice && $0 != .pinReview }) { return .needsYou }
        if facts.latestRun?.status == .queuedToMerge { return .queuedToMerge }
        if let run = facts.latestRun, run.isActive {
            return facts.currentStep?.kind == .check || facts.currentStep?.kind == .gates ? .inReview : .building
        }
        if facts.commanderIsWorking { return .building }
        if facts.isFinished { return .finished }
        if let run = facts.latestRun, run.status == .succeeded { return .finished }
        return .idle
    }

    private static func isOnlyAwaitingApproval(_ facts: Facts) -> Bool {
        facts.pendingPermissions == 0 && !facts.hasOpenProposal && facts.openRequests.allSatisfy(readyToMergeKinds.contains)
    }
}
