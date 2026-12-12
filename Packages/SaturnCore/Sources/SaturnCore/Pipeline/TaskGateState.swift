import Foundation

public enum TaskGateState: Sendable, Hashable {
    case waiting
    case accepted
    case sentBack

    public static func of(run: Run, hold: RunHold?, timeline: RunTimeline, stepId: Int64) -> TaskGateState {
        if run.isActive, hold?.reason == .gates, hold?.runStepId == stepId { return .waiting }
        let entry = timeline.entries.first { $0.id == stepId }
        if run.isActive, entry == nil || entry?.status == .waitingOnYou { return .waiting }
        return entry?.outcome == StepOutcome.changesRequested ? .sentBack : .accepted
    }
}
