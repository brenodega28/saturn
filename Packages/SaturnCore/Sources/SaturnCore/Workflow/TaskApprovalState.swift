import Foundation

public enum TaskApprovalState: Sendable, Hashable {
    case waiting
    case approved(merged: Bool, error: String?)
    case changesRequested

    public static func of(run: Run, hold: RunHold?, timeline: RunTimeline, stepId: Int64) -> TaskApprovalState {
        if hold?.reason == .approval, hold?.runStepId == stepId, run.isActive { return .waiting }
        guard let entry = timeline.entries.first(where: { $0.id == stepId }) else { return .waiting }
        if entry.status == .waitingOnYou, run.isActive { return .waiting }
        guard entry.outcome == StepOutcome.approved else { return .changesRequested }
        if run.status == .succeeded { return .approved(merged: true, error: nil) }
        let finish = timeline.entries.last { $0.id > stepId && $0.stepId == WorkflowDefinition.endStepID }
        if finish?.status == .failed || !run.isActive {
            return .approved(merged: false, error: finish?.summary ?? run.lastError ?? "The run stopped before merging.")
        }
        return .approved(merged: false, error: nil)
    }
}
