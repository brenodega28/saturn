import SaturnCore
import SaturnUI
import SwiftUI

enum CommanderTaskSection: CaseIterable {
    case needsYou, running, readyToMerge

    var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .running: "Running"
        case .readyToMerge: "Ready to merge"
        }
    }

    var color: Color {
        switch self {
        case .needsYou: Tokens.need
        case .running: Tokens.build
        case .readyToMerge: Tokens.ready
        }
    }

    init?(_ group: ChatGroup) {
        switch group {
        case .needsYou: self = .needsYou
        case .inProgress, .notStarted: self = .running
        case .readyToMerge, .mergeQueue: self = .readyToMerge
        case .finished: return nil
        }
    }
}

struct CommanderTaskRow: Identifiable, Hashable {
    let summary: ChatSummary
    var step: String?
    var projectName: String?

    var id: String { summary.id }
}

struct CommanderTaskGroup: Identifiable, Hashable {
    let section: CommanderTaskSection
    let rows: [CommanderTaskRow]

    var id: CommanderTaskSection { section }
}

enum CommanderTasks {
    static func groups(_ summaries: [ChatSummary], showsProject: Bool, step: (ChatSummary) -> String? = { _ in nil }) -> [CommanderTaskGroup] {
        let grouped = ChatGroup.groupedTasks(summaries, chat: \.chat, stage: \.stage, lastActivity: \.lastActivity, queueEntry: \.queueEntry)
        var bySection: [CommanderTaskSection: [CommanderTaskRow]] = [:]
        for group in [ChatGroup.needsYou, .inProgress, .notStarted, .readyToMerge, .mergeQueue] {
            guard let section = CommanderTaskSection(group) else { continue }
            let rows = (grouped[group] ?? []).map { summary in
                CommanderTaskRow(
                    summary: summary,
                    step: section == .running ? step(summary) : nil,
                    projectName: showsProject ? summary.project.name : nil
                )
            }
            bySection[section, default: []] += rows
        }
        return CommanderTaskSection.allCases.compactMap { section in
            bySection[section].flatMap { $0.isEmpty ? nil : CommanderTaskGroup(section: section, rows: $0) }
        }
    }

    static func emptyMessage(_ summaries: [ChatSummary]) -> String {
        let grouped = ChatGroup.groupedTasks(summaries, chat: \.chat, stage: \.stage, lastActivity: \.lastActivity, queueEntry: \.queueEntry)
        return grouped[.finished, default: []].isEmpty ? "No tasks yet. Ask the Commander to start one." : "No active tasks."
    }

    static func step(_ lines: [TaskActivityLine]) -> String? {
        guard let line = lines.last(where: \.isRunning) else { return nil }
        guard let action = line.actions.last else { return line.agentName }
        return "\(line.agentName) · \(action.label)"
    }
}

enum CommanderQueue {
    static func reordered(_ ids: [Int64], moving id: Int64, to index: Int) -> [Int64] {
        guard let from = ids.firstIndex(of: id) else { return ids }
        var result = ids
        result.remove(at: from)
        result.insert(id, at: min(max(index, 0), result.count))
        return result
    }

    static func shifted(_ ids: [Int64], moving id: Int64, by offset: Int) -> [Int64] {
        guard let from = ids.firstIndex(of: id) else { return ids }
        return reordered(ids, moving: id, to: from + offset)
    }
}

struct CommanderSpend: Equatable {
    var today = 0.0
    var week = 0.0

    static func of(costs: [(date: Date, cost: Double)], now: Date = .now) -> CommanderSpend {
        let days = WeekSpend.byDay(costs, weekOf: now)
        guard let start = UsagePeriod.week.start(at: now) else { return CommanderSpend() }
        let index = Calendar.current.dateComponents([.day], from: start, to: now).day ?? -1
        return CommanderSpend(today: days.indices.contains(index) ? days[index] : 0, week: days.reduce(0, +))
    }

    static func + (lhs: CommanderSpend, rhs: CommanderSpend) -> CommanderSpend {
        CommanderSpend(today: lhs.today + rhs.today, week: lhs.week + rhs.week)
    }
}

struct LimitBar: Identifiable, Equatable {
    let title: String
    let percent: Int
    let caption: String?

    var id: String { title }
    var severity: PlanUsageSeverity { PlanUsageSeverity(percent: percent) }
}

struct CommanderLimits: Equatable {
    var bars: [LimitBar] = []
    var note: String?

    init(bars: [LimitBar] = [], note: String? = nil) {
        self.bars = bars
        self.note = note
    }

    init(_ limits: PlanLimits?) {
        guard let limits else {
            self.init(note: "Checking plan limits…")
            return
        }
        var reported: [[LimitBar]] = []
        var note: String?
        if let claude = limits.claude {
            if claude.needsKeychainAccess {
                note = "Claude needs keychain access"
            } else if claude.needsSignIn {
                note = "Claude is not signed in"
            }
            var group: [LimitBar] = []
            if let session = claude.session { group.append(Self.bar("Claude 5-hour", session, showsDay: false)) }
            if let week = claude.week { group.append(Self.bar("Claude weekly", week, showsDay: true)) }
            reported.append(group)
        }
        if let antigravity = limits.antigravity, !antigravity.notInstalled, !antigravity.needsSignIn {
            for quotaGroup in PlanLimitsDisplay.groups(antigravity.quotas) {
                var group: [LimitBar] = []
                if let quota = quotaGroup.fiveHour { group.append(Self.bar("\(quotaGroup.name) 5-hour", quota, showsDay: false)) }
                if let quota = quotaGroup.weekly { group.append(Self.bar("\(quotaGroup.name) weekly", quota, showsDay: true)) }
                reported.append(group)
            }
        }
        reported.removeAll(where: \.isEmpty)
        let bars = reported.filter { group in group.contains { $0.percent > 0 } }.flatMap { $0 }
        let emptyNote = reported.isEmpty ? "No plan usage reported" : "No plan usage yet"
        self.init(bars: bars, note: bars.isEmpty ? note ?? emptyNote : note)
    }

    private static func bar(_ title: String, _ window: PlanLimits.Window, showsDay: Bool) -> LimitBar {
        LimitBar(title: title, percent: PlanUsageDisplay.percent(window.utilization), caption: PlanLimitsDisplay.resets(window.resetsAt, showsDay: showsDay))
    }

    private static func bar(_ title: String, _ quota: AntigravityQuota, showsDay: Bool) -> LimitBar {
        LimitBar(title: title, percent: 100 - PlanUsageDisplay.percent(quota.remaining), caption: PlanLimitsDisplay.resets(quota.resetsAt, showsDay: showsDay))
    }
}
