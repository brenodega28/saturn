import Foundation

public enum SubtaskStatus: String, Sendable, Hashable, CaseIterable {
    case running
    case reviewing
    case yourCall
    case queued
    case done
    case stuck
    case failed
    case stopped

    public static func of(_ state: WorkerState, isChecker: Bool) -> SubtaskStatus {
        switch state {
        case .working: isChecker ? .reviewing : .running
        case .waitingOnYou: .yourCall
        case .queued, .idle: .queued
        case .done: .done
        case .stopped: .stopped
        case .stuck: .stuck
        case .failed: .failed
        }
    }

    public var label: String {
        switch self {
        case .running: "Running"
        case .reviewing: "Reviewing"
        case .yourCall: "Your call"
        case .queued: "Queued"
        case .done: "Done"
        case .stuck: "Stuck"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }

    public var isDone: Bool { self == .done }

    public static func summary(total: Int, done: Int) -> String {
        "\(total) subtask\(total == 1 ? "" : "s") · \(done) done"
    }
}
