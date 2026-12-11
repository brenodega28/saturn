import Foundation

public enum FinishPhase: String, Codable, Sendable, Hashable, CaseIterable {
    case preparingDelivery
    case queueing
    case queued
    case failed
}

public struct FinishProgress: Codable, Sendable, Hashable {
    public var runId: Int64
    public var phase: FinishPhase
    public var position: Int?
    public var error: String?

    public init(runId: Int64, phase: FinishPhase, position: Int? = nil, error: String? = nil) {
        self.runId = runId
        self.phase = phase
        self.position = position
        self.error = error
    }

    public var label: String {
        switch phase {
        case .preparingDelivery: "Preparing the delivery branch…"
        case .queueing: "Adding to the merge queue…"
        case .queued: position.map { "Queued to merge (#\($0))" } ?? "Queued to merge"
        case .failed: error ?? "Finishing failed."
        }
    }

    public var isWorking: Bool { phase == .preparingDelivery || phase == .queueing }

    public var isFailed: Bool { phase == .failed }

    /// What an approval card shows for a run once it has been approved; nil while it still waits or after it has moved on.
    public static func shown(run: Run, hold: RunHold?, live: LiveState) -> FinishProgress? {
        guard let runId = run.id else { return nil }
        let reported = live.finishProgress?.first { $0.runId == runId }
        if let hold {
            guard hold.stepId == WorkflowDefinition.endStepID, hold.reason == .stepFailed || hold.reason == .timedOut else { return nil }
            let error = reported?.phase == .failed ? reported?.error : nil
            return FinishProgress(runId: runId, phase: .failed, error: error ?? run.lastError ?? hold.message)
        }
        switch run.status {
        case .queuedToMerge:
            let place = live.mergeQueue?.first { $0.runId == runId }?.position ?? reported?.position
            return FinishProgress(runId: runId, phase: .queued, position: place)
        case .running, .pending:
            guard run.currentStep == WorkflowDefinition.endStepID else { return nil }
            if let reported, reported.phase != .failed { return reported }
            return FinishProgress(runId: runId, phase: .preparingDelivery)
        default:
            return nil
        }
    }
}

@MainActor
public protocol MemoryUpdating: AnyObject {
    var updatingAgentIDs: Set<Int64> { get }
    func updateMemories(after run: Run) async
}

extension PinnedMemoryUpdater: MemoryUpdating {}

extension RunTimeline {
    public var approvedEntry: Entry? { entries.last { $0.outcome == StepOutcome.approved } }
}
