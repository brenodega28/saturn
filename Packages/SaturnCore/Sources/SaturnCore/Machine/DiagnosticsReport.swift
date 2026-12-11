import Foundation

public enum MachineFixID: String, Codable, Sendable, Hashable {
    case showTopApps, openDocker

    public var title: String {
        switch self {
        case .showTopApps: "Show top apps"
        case .openDocker: "Open Docker"
        }
    }
}

public struct DiagnosticFix: Codable, Sendable, Hashable {
    public var id: MachineFixID
    public var title: String

    public init(_ id: MachineFixID) {
        self.id = id
        self.title = id.title
    }
}

public struct DiagnosticCheck: Codable, Sendable, Hashable, Identifiable {
    public enum State: String, Codable, Sendable, Hashable {
        case waiting, running, ok, warn, fail

        public var isFinished: Bool { self == .ok || self == .warn || self == .fail }
    }

    public var id: String
    public var name: String
    public var state: State
    public var result: String?
    public var note: String?
    public var fix: DiagnosticFix?

    public init(id: String, name: String, state: State = .waiting, result: String? = nil, note: String? = nil, fix: DiagnosticFix? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.result = result
        self.note = note
        self.fix = fix
    }

    public var needsAttention: Bool { state == .warn || state == .fail }
}

public struct DiagnosticsReport: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable, Hashable {
        case running, done
    }

    public var state: State
    public var startedAt: Date
    public var durationMs: Double?
    public var checks: [DiagnosticCheck]

    public init(state: State, startedAt: Date, durationMs: Double? = nil, checks: [DiagnosticCheck]) {
        self.state = state
        self.startedAt = startedAt
        self.durationMs = durationMs
        self.checks = checks
    }

    public var isRunning: Bool { state == .running }

    public var finishedCount: Int { checks.filter(\.state.isFinished).count }

    public var current: DiagnosticCheck? { checks.first { $0.state == .running } }

    public var attentionCount: Int { checks.filter(\.needsAttention).count }

    public var progress: Double {
        guard !checks.isEmpty else { return 0 }
        let running = current == nil ? 0 : 0.5
        return (Double(finishedCount) + running) / Double(checks.count)
    }

    public var progressText: String {
        "\(min(finishedCount + 1, checks.count)) of \(checks.count)"
    }

    public var checkingText: String {
        "Checking \((current ?? checks.first { $0.state == .waiting })?.name.lowercased() ?? "")…"
    }

    public var outcome: String {
        let attention = attentionCount
        if attention == 0 { return "All \(checks.count) passed" }
        return "\(checks.count - attention) passed · \(attention) to look at"
    }

    public var shortOutcome: String {
        attentionCount == 0 ? "all passed" : "\(attentionCount) to look at"
    }

    public var durationText: String {
        guard let durationMs else { return "" }
        let seconds = durationMs / 1000
        return seconds < 10 ? String(format: "%.1f s", seconds) : "\(Int(seconds.rounded())) s"
    }

    public func lastRunText(now: Date = .now) -> String {
        "Last run \(Self.ago(startedAt, now: now)) · \(shortOutcome)"
    }

    public func footer(now: Date = .now) -> String {
        "Ran \(Self.ago(startedAt, now: now)) · \(durationText)"
    }

    public static let idleFooter = "Takes about 20 seconds. Nothing is changed on the machine."

    static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        switch minutes {
        case ..<1: return "just now"
        case ..<60: return "\(minutes) min ago"
        case ..<1440:
            let hours = minutes / 60
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        default:
            let days = minutes / 1440
            return days == 1 ? "yesterday" : "\(days) days ago"
        }
    }
}
