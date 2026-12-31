import Foundation
import SaturnCore

enum RunCardTone: Int, Comparable {
    case idle
    case build
    case done
    case stuck

    static func < (lhs: RunCardTone, rhs: RunCardTone) -> Bool { lhs.rawValue < rhs.rawValue }

    init(_ state: AppInstanceState) {
        switch state {
        case .stopped: self = .idle
        case .starting: self = .build
        case .running: self = .done
        case .failed: self = .stuck
        }
    }
}

struct RunCardSummary: Equatable {
    let running: Int
    let starting: Int
    let crashed: Int
    let stopped: Int
    let tone: RunCardTone

    init(_ instances: [AppInstance]) {
        running = instances.count { $0.state == .running }
        starting = instances.count { $0.state == .starting }
        crashed = instances.count { $0.state == .failed }
        stopped = instances.count { $0.state == .stopped }
        tone = instances.map { RunCardTone($0.state) }.max() ?? .idle
    }

    var title: String {
        if running > 0 { return "Running \(Self.apps(running))" }
        if starting > 0 { return "Starting \(Self.apps(starting))" }
        if crashed > 0 { return "An app crashed" }
        return "Nothing running"
    }

    func subtitle(host: String?) -> String {
        let counts = [(running, "running"), (starting, "starting"), (crashed, "crashed"), (stopped, "stopped")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
        return (counts + [host.map { "on \($0)" } ?? "on this Mac"]).joined(separator: " · ")
    }

    func showsStopAll(isOpen: Bool) -> Bool {
        isOpen && running + starting > 1
    }

    private static func apps(_ count: Int) -> String {
        count == 1 ? "1 app" : "\(count) apps"
    }
}

enum RunCardAction: Equatable {
    case logs
    case restart
    case stop
    case start

    static func shown(for state: AppInstanceState) -> [RunCardAction] {
        switch state {
        case .starting: [.logs, .stop]
        case .running: [.logs, .restart, .stop]
        case .failed: [.logs, .restart]
        case .stopped: [.logs, .start]
        }
    }
}

enum RunCardMeta: Hashable {
    case branch(String)
    case text(String)
}

struct RunCardLogLine: Equatable {
    let text: String
    let date: Date?
}

enum RunCardText {
    static let fixLogLimit = 20

    static func stateLabel(_ instance: AppInstance) -> String {
        switch instance.state {
        case .starting: "Starting…"
        case .running: "Running"
        case .stopped: "Stopped"
        case .failed: instance.exitCode.map { "Crashed · exit \($0)" } ?? "Crashed"
        }
    }

    static func meta(_ instance: AppInstance, now: Date) -> [RunCardMeta] {
        var items = instance.branch.map { [RunCardMeta.branch($0)] } ?? []
        switch instance.state {
        case .running:
            if let startedAt = instance.startedAt { items.append(.text("up \(age(from: startedAt, to: now))")) }
            if let bytes = instance.memoryBytes { items.append(.text(memory(bytes))) }
        case .starting:
            if let startedAt = instance.startedAt { items.append(.text("started \(age(from: startedAt, to: now)) ago")) }
        case .stopped, .failed:
            if let date = instance.lastLog?.date { items.append(.text("last output \(age(from: date, to: now)) ago")) }
        }
        return items
    }

    static func logLine(_ instance: AppInstance) -> RunCardLogLine {
        let output = instance.lastLog.map { RunCardLogLine(text: $0.text, date: $0.date) }
        let error = instance.error.map { RunCardLogLine(text: $0, date: nil) }
        if instance.state == .failed, instance.exitCode == nil, let error { return error }
        return output ?? (instance.state == .failed ? error : nil) ?? RunCardLogLine(text: "No output yet", date: nil)
    }

    static func age(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        switch seconds {
        case ..<60: return "\(seconds)s"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86400: return "\(seconds / 3600)h"
        default: return "\(seconds / 86400)d"
        }
    }

    static func logAge(from date: Date, to now: Date) -> String {
        now.timeIntervalSince(date) < 5 ? "now" : "\(age(from: date, to: now)) ago"
    }

    static func memory(_ bytes: Int64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        guard megabytes >= 1024 else { return "\(Int(megabytes.rounded())) MB" }
        return String(format: "%.1f GB", megabytes / 1024)
    }

    static func address(port: Int) -> String {
        "localhost:\(port)"
    }

    static func url(port: Int) -> URL? {
        URL(string: "http://\(address(port: port))")
    }

    static func fixMessage(for instance: AppInstance, lines: [AppLogLine]?) -> String {
        let cause = instance.exitCode.map { "exited with code \($0)" }
            ?? instance.error.map { "crashed: \($0)" }
            ?? "crashed"
        let opening = "The app “\(instance.name)” \(cause). Please find the cause and fix it."
        let fetched = lines ?? []
        let output = (fetched.isEmpty ? instance.lastLog.map { [$0] } ?? [] : fetched).suffix(fixLogLimit).map(\.text)
        guard !output.isEmpty else { return "\(opening)\n\nNo output was captured." }
        var fence = "```"
        while output.contains(where: { $0.contains(fence) }) { fence += "`" }
        return "\(opening)\n\nLast output:\n\(fence)\n\(output.joined(separator: "\n"))\n\(fence)"
    }
}
