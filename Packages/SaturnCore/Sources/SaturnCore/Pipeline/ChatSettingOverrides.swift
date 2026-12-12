import Foundation

public enum ChatSetting: Hashable, Sendable, CaseIterable {
    case mode
    case grill
    case model
}

public enum ChatSettingChange: Hashable, Sendable {
    case mode(PlanMode)
    case grill(GrillLevel)
    case model(String, ChatEffort)

    public var setting: ChatSetting {
        switch self {
        case .mode: .mode
        case .grill: .grill
        case .model: .model
        }
    }
}

public struct ChatSettings: Hashable, Sendable {
    public var mode: PlanMode
    public var grill: GrillLevel
    public var model: String
    public var effort: ChatEffort

    public init(mode: PlanMode, grill: GrillLevel, model: String, effort: ChatEffort) {
        self.mode = mode
        self.grill = grill
        self.model = model
        self.effort = effort
    }

    mutating func apply(_ change: ChatSettingChange) {
        switch change {
        case .mode(let mode): self.mode = mode
        case .grill(let grill): self.grill = grill
        case .model(let model, let effort):
            self.model = model
            self.effort = effort
        }
    }
}

/// Chat settings the user picked that the daemon hasn't confirmed into the replica yet, so the composer shows them at once.
/// A confirmed change keeps showing until the replica revision moves past the reply, because the daemon sends its changes before replying.
public struct ChatSettingOverrides: Equatable, Sendable {
    public struct Ticket: Hashable, Sendable {
        let chatID: Int64
        let setting: ChatSetting
        let generation: Int
    }

    private struct Key: Hashable, Sendable {
        let chatID: Int64
        let setting: ChatSetting
    }

    private struct Entry: Equatable, Sendable {
        var change: ChatSettingChange
        var generation: Int
        var confirmedAt: Int?
    }

    private var entries: [Key: Entry] = [:]
    private var generation = 0

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    public mutating func apply(_ change: ChatSettingChange, chatID: Int64) -> Ticket {
        generation += 1
        let key = Key(chatID: chatID, setting: change.setting)
        entries[key] = Entry(change: change, generation: generation, confirmedAt: nil)
        return Ticket(chatID: chatID, setting: change.setting, generation: generation)
    }

    /// Only the latest change for a setting decides: an older reply can't confirm or revert a newer pick.
    public mutating func finish(_ ticket: Ticket, succeeded: Bool, revision: Int) {
        let key = Key(chatID: ticket.chatID, setting: ticket.setting)
        guard entries[key]?.generation == ticket.generation else { return }
        if succeeded {
            entries[key]?.confirmedAt = revision
        } else {
            entries[key] = nil
        }
    }

    public func isPending(_ setting: ChatSetting, chatID: Int64) -> Bool {
        guard let entry = entries[Key(chatID: chatID, setting: setting)] else { return false }
        return entry.confirmedAt == nil
    }

    public func pendingChange(_ setting: ChatSetting, chatID: Int64, revision: Int) -> ChatSettingChange? {
        guard let entry = entries[Key(chatID: chatID, setting: setting)] else { return nil }
        if let confirmedAt = entry.confirmedAt, revision > confirmedAt { return nil }
        return entry.change
    }

    public func settings(_ stored: ChatSettings, chatID: Int64, revision: Int) -> ChatSettings {
        var shown = stored
        for setting in ChatSetting.allCases {
            if let change = pendingChange(setting, chatID: chatID, revision: revision) { shown.apply(change) }
        }
        return shown
    }

    public mutating func prune(revision: Int) {
        entries = entries.filter { _, entry in entry.confirmedAt.map { revision <= $0 } ?? true }
    }
}
