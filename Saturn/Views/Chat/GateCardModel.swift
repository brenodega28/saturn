import Foundation
import SaturnCore

struct GateFileRow: Equatable {
    var path: String
    var note: String?
}

struct GateFindingRow: Identifiable, Equatable {
    enum Tone: Equatable {
        case decide
        case warning

        var tag: String { self == .decide ? "Decide" : "Warning" }
    }

    var id: Int
    var tone: Tone
    var title: String
    var detail: String
    var agentName: String?
    var value: Double?
    var limit: Double?
    var files: [GateFileRow] = []

    var barMax: Double? {
        guard let value, let limit else { return nil }
        return max(value, limit) * 1.5
    }

    var valueFraction: Double? {
        guard let value, let barMax, barMax > 0 else { return nil }
        return min(value / barMax, 1)
    }

    var limitFraction: Double? {
        guard let limit, let barMax, barMax > 0 else { return nil }
        return min(limit / barMax, 1)
    }

    var barLabel: (value: String, limit: String)? {
        guard let value, let limit else { return nil }
        return (Self.format(value), "limit \(Self.format(limit))")
    }

    static func format(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(format: "%.1f", number)
    }
}

enum GateFindingAdapter {
    static func rows(from findings: [GateFinding]) -> [GateFindingRow] {
        findings.enumerated().map { index, finding in
            GateFindingRow(
                id: index,
                tone: finding.severity == .blocking ? .decide : .warning,
                title: finding.title,
                detail: finding.detail,
                agentName: finding.agentName,
                value: nil,
                limit: nil,
                files: finding.file.map { [GateFileRow(path: $0, note: finding.line.map { ":\($0)" })] } ?? []
            )
        }
    }
}

enum GateCardSummary {
    static func decisions(_ rows: [GateFindingRow]) -> Int { rows.filter { $0.tone == .decide }.count }
    static func warnings(_ rows: [GateFindingRow]) -> Int { rows.filter { $0.tone == .warning }.count }

    static func heading(_ rows: [GateFindingRow], fallback: String) -> String {
        guard !rows.isEmpty else { return fallback }
        return "\(rows.count) gate finding\(rows.count == 1 ? "" : "s") need\(rows.count == 1 ? "s" : "") your decision"
    }

    static func detailsLabel(_ rows: [GateFindingRow]) -> String {
        let decisions = decisions(rows)
        let warnings = warnings(rows)
        var parts: [String] = []
        if decisions > 0 { parts.append("\(decisions) decision\(decisions == 1 ? "" : "s")") }
        if warnings > 0 { parts.append("\(warnings) warning\(warnings == 1 ? "" : "s")") }
        return "\(rows.count) finding\(rows.count == 1 ? "" : "s") · \(parts.joined(separator: ", "))"
    }

    static func decisionChip(_ rows: [GateFindingRow]) -> String? {
        let decisions = rows.filter { $0.tone == .decide }
        guard !decisions.isEmpty else { return nil }
        if decisions.count == 1, let value = decisions[0].barLabel {
            return "Decide · \(value.value), \(value.limit)"
        }
        return "Decide · \(decisions.count) finding\(decisions.count == 1 ? "" : "s")"
    }

    static func warningChip(_ rows: [GateFindingRow]) -> String? {
        let count = warnings(rows)
        guard count > 0 else { return nil }
        return "\(count) warning\(count == 1 ? "" : "s")"
    }

    static func afterChecksOf(_ rows: [GateFindingRow]) -> String? {
        rows.compactMap(\.agentName).first.map { "after \($0)’s checks" }
    }

    static func footText(_ phase: CardPhase, stoppedAt: Date?) -> String {
        switch phase {
        case .allowed: "You accepted these findings. The Pilot moved on to review."
        case .stopped:
            "Stopped\(stoppedAt.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? ""). All agents on this task are paused until you send a message."
        default: "Continue to accept them, or send the work back with these findings."
        }
    }

    static func pillText(_ phase: CardPhase, resolvedAt: Date?) -> String {
        switch phase {
        case .allowed: "Allowed by you\(resolvedAt.map { " · \($0.formatted(date: .omitted, time: .shortened))" } ?? "")"
        case .stopped: "Stopped · waiting for your message"
        default: "Needs your decision"
        }
    }
}

extension CardPhase {
    static func gate(isPending: Bool, stoppedAt: Date?) -> CardPhase {
        if stoppedAt != nil { return .stopped }
        return isPending ? .waiting : .allowed
    }
}
