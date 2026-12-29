import Foundation
import SaturnCore

enum CardPhase: Equatable {
    case waiting
    case started
    case stopped
    case allowed
    case closed

    var isWaiting: Bool { self == .waiting }
}

enum ModelTier: Int, Equatable {
    case haiku = 1
    case sonnet = 2
    case opus = 3

    init(model: String?) {
        let id = model?.lowercased() ?? ""
        if id.contains("opus") {
            self = .opus
        } else if id.contains("haiku") {
            self = .haiku
        } else {
            self = .sonnet
        }
    }

    var cost: Double {
        switch self {
        case .opus: 2.6
        case .sonnet: 0.9
        case .haiku: 0.3
        }
    }

    var priceMark: String { String(repeating: "$", count: rawValue) }

    var title: String {
        switch self {
        case .opus: "Opus"
        case .sonnet: "Sonnet"
        case .haiku: "Haiku"
        }
    }

    var blurb: String {
        switch self {
        case .opus: "Deepest reasoning. For work where a subtle mistake ruins the result."
        case .sonnet: "Balanced. Fast and strong for well-scoped changes."
        case .haiku: "Fastest and cheapest. Good for running commands and checks."
        }
    }

    static let pickable: [ModelTier] = [.opus, .sonnet, .haiku]

    var modelID: String {
        switch self {
        case .opus: "opus"
        case .sonnet: "sonnet"
        case .haiku: "haiku"
        }
    }
}

struct SpecCrewRow: Identifiable, Equatable {
    var index: Int
    var role: String
    var name: String
    var kind: AgentKind
    var slot: String
    var model: String?
    var leadRole: String?
    var leadModel: String?
    var reason: String?

    var id: Int { index }
    var leadPickRole: String { leadRole ?? role }
    var leadPickModel: String? { leadModel ?? model }
    var isAgentChanged: Bool { leadRole.map { $0 != role } ?? false }
    var isModelChanged: Bool { leadModel.map { $0 != model } ?? false }
    var isChanged: Bool { isAgentChanged || isModelChanged }
    var tier: ModelTier { ModelTier(model: model) }
    var access: SpecCrewAccess { kind == .builder ? .ownWorktree : .readsOthers }
}

enum SpecCrewAccess: Equatable {
    case ownWorktree
    case readsOthers

    var title: String {
        switch self {
        case .ownWorktree: "Own worktree"
        case .readsOthers: "Reads others’"
        }
    }

    var symbol: String {
        switch self {
        case .ownWorktree: "arrow.triangle.branch"
        case .readsOthers: "eye"
        }
    }
}

struct SpecCrewInput: Equatable {
    var rows: [SpecCrewRow]
    var agents: [AgentProfile]

    static func live(workers: [SpecWorker], agents: [AgentProfile]) -> SpecCrewInput {
        SpecCrewInput(rows: SpecCrewSlots.rows(workers: workers, agents: agents), agents: agents)
    }
}

enum SpecCrewSlots {
    static func rows(workers: [SpecWorker], agents: [AgentProfile]) -> [SpecCrewRow] {
        let slots = slotTitles(kinds: workers.map(\.kind))
        return workers.enumerated().map { index, worker in
            SpecCrewRow(
                index: index,
                role: worker.role,
                name: agents.first { $0.id == worker.role }?.name ?? worker.name,
                kind: worker.kind,
                slot: slots[index],
                model: worker.model,
                leadRole: nil,
                leadModel: nil,
                reason: worker.modelReason ?? worker.reason
            )
        }
    }

    static func slotTitles(kinds: [AgentKind]) -> [String] {
        var seen: [AgentKind: Int] = [:]
        return kinds.map { kind in
            let position = seen[kind, default: 0]
            seen[kind] = position + 1
            guard kinds.filter({ $0 == kind }).count > 1 else { return kind.name }
            let letter = Character(UnicodeScalar(UInt8(ascii: "A") + UInt8(min(position, 25))))
            return "\(kind.name) \(letter)"
        }
    }

    static func options(for row: SpecCrewRow, agents: [AgentProfile]) -> [AgentProfile] {
        agents.filter { $0.kind == row.kind }
    }
}

enum SpecCrewSummary {
    static func changeCount(_ rows: [SpecCrewRow]) -> Int {
        rows.filter(\.isChanged).count
    }

    static func changeNote(_ rows: [SpecCrewRow]) -> String {
        let count = changeCount(rows)
        switch count {
        case 0: return "These are the Lead’s picks"
        case 1: return "1 change from the Lead’s picks"
        default: return "\(count) changes from the Lead’s picks"
        }
    }

    static func estimate(models: [String?]) -> ClosedRange<Int> {
        let sum = models.reduce(0.0) { $0 + ModelTier(model: $1).cost }
        return Int(sum.rounded())...Int((sum * 1.6).rounded())
    }

    static func estimate(_ rows: [SpecCrewRow]) -> ClosedRange<Int> {
        estimate(models: rows.map(\.model))
    }

    static func dollars(_ range: ClosedRange<Int>) -> String {
        "$\(range.lowerBound)–\(range.upperBound)"
    }

    static func footerEstimate(_ rows: [SpecCrewRow]) -> String {
        "About \(dollars(estimate(rows)))"
    }

    static func metaEstimate(_ rows: [SpecCrewRow]) -> String {
        "\(dollars(estimate(rows))) estimated"
    }

    static func changedHelp(_ row: SpecCrewRow, agents: [AgentProfile]) -> String {
        let leadAgent = agents.first { $0.id == row.leadPickRole }?.name ?? row.leadPickRole
        let leadModel = ModelTier(model: row.leadPickModel).title
        return "Changed by you · the Lead picked \(leadAgent) · \(leadModel)"
    }
}

extension CardPhase {
    static func spec(status: ProposalStatus, stoppedAt: Date?) -> CardPhase {
        switch status {
        case .open: stoppedAt == nil ? .waiting : .stopped
        case .started, .starting, .applied: stoppedAt == nil ? .started : .stopped
        case .dismissed, .denied: .closed
        }
    }
}
