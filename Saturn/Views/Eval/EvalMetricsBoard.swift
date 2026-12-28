#if DEBUG
import Foundation
import SaturnCore

struct EvalProjectKey: Hashable, Identifiable, Sendable {
    let daemonID: String
    let projectID: Int64

    var id: String { "\(daemonID)/\(projectID)" }
}

struct EvalProjectRow: Identifiable, Hashable {
    let machine: EvalMachine
    let metrics: EvalProjectMetrics

    var key: EvalProjectKey { EvalProjectKey(daemonID: machine.daemonID, projectID: metrics.projectID) }
    var id: String { key.id }
}

struct EvalProjectOption: Identifiable, Hashable {
    let key: EvalProjectKey
    let title: String

    var id: String { key.id }
}

struct EvalHeadline: Equatable {
    var runs = 0
    var outcomes = EvalOutcomeCounts()
    var costUSD = 0.0
    var userInterventions = 0
    var firstTryRate: Double?
    var reworkRate: Double?
    var checkFailFirstRate: Double?
    var sentBackRate: Double?
    var costPerApprovedUSD: Double?
    var medianMinutesToMerge: Double?

    var approved: Int { outcomes.mergedFirstTry + outcomes.mergedAfterRework }
}

enum EvalWeighted {
    static func mean(_ samples: [(value: Double?, weight: Int)]) -> Double? {
        let present = samples.compactMap { sample in sample.value.map { (value: $0, weight: sample.weight) } }
        let total = present.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        return present.reduce(0) { $0 + $1.value * Double($1.weight) } / Double(total)
    }

    static func costPerApproved(cost: Double, approved: Int) -> Double? {
        approved > 0 ? cost / Double(approved) : nil
    }
}

struct EvalMetricsBoard: Equatable {
    let machines: [EvalMachine]
    let projects: [EvalProjectRow]
    let weeks: [EvalWeekMetrics]
    let configs: [EvalConfigMetrics]
    let headline: EvalHeadline

    var isEmpty: Bool { projects.isEmpty }

    init(reports: [EvalMetrics], selection: EvalProjectKey? = nil) {
        let merged = Self.mergeByMachine(reports)
        let rows = merged.flatMap { report in
            report.projects.map { EvalProjectRow(machine: report.machine, metrics: $0) }
        }
        .filter { selection == nil || $0.key == selection }
        let included = merged.filter { report in selection == nil || report.machine.daemonID == selection?.daemonID }
        machines = included.map(\.machine)
        projects = rows
        weeks = Self.mergeWeeks(included.flatMap(\.weeks))
        configs = Self.mergeConfigs(included.flatMap(\.byConfig))
        headline = Self.headline(rows.map(\.metrics))
    }

    var options: [EvalProjectOption] {
        let multiple = Set(projects.map(\.machine.daemonID)).count > 1
        return projects.map { row in
            EvalProjectOption(key: row.key, title: multiple ? "\(row.machine.name) · \(row.metrics.name)" : row.metrics.name)
        }
    }

    static func mergeByMachine(_ reports: [EvalMetrics]) -> [EvalMetrics] {
        var latest: [String: EvalMetrics] = [:]
        for report in reports { latest[report.machine.daemonID] = report }
        return latest.values.sorted {
            ($0.machine.name, $0.machine.daemonID) < ($1.machine.name, $1.machine.daemonID)
        }
    }

    static func headline(_ projects: [EvalProjectMetrics]) -> EvalHeadline {
        var result = EvalHeadline()
        for project in projects {
            result.runs += project.runs
            result.costUSD += project.costUSD
            result.userInterventions += project.userInterventions
            result.outcomes.mergedFirstTry += project.outcomes.mergedFirstTry
            result.outcomes.mergedAfterRework += project.outcomes.mergedAfterRework
            result.outcomes.closed += project.outcomes.closed
            result.outcomes.failed += project.outcomes.failed
        }
        func mean(_ value: KeyPath<EvalProjectMetrics, Double?>) -> Double? {
            EvalWeighted.mean(projects.map { ($0[keyPath: value], $0.runs) })
        }
        result.firstTryRate = mean(\.firstTryRate)
        result.reworkRate = mean(\.reworkRate)
        result.checkFailFirstRate = mean(\.checkFailFirstRate)
        result.sentBackRate = mean(\.sentBackRate)
        result.medianMinutesToMerge = mean(\.medianMinutesToMerge)
        result.costPerApprovedUSD = EvalWeighted.costPerApproved(cost: result.costUSD, approved: result.approved)
        return result
    }

    static func mergeWeeks(_ weeks: [EvalWeekMetrics]) -> [EvalWeekMetrics] {
        Dictionary(grouping: weeks, by: \.start).map { start, group in
            let cost = group.reduce(0) { $0 + $1.costUSD }
            let approved = group.reduce(0) { $0 + $1.approvedChanges }
            func mean(_ value: KeyPath<EvalWeekMetrics, Double?>) -> Double? {
                EvalWeighted.mean(group.map { ($0[keyPath: value], $0.runs) })
            }
            return EvalWeekMetrics(
                start: start, runs: group.reduce(0) { $0 + $1.runs }, approvedChanges: approved,
                firstTryRate: mean(\.firstTryRate), reworkRate: mean(\.reworkRate),
                checkFailFirstRate: mean(\.checkFailFirstRate), costUSD: cost,
                costPerApprovedUSD: EvalWeighted.costPerApproved(cost: cost, approved: approved)
            )
        }
        .sorted { $0.start < $1.start }
    }

    static func mergeConfigs(_ configs: [EvalConfigMetrics]) -> [EvalConfigMetrics] {
        Dictionary(grouping: configs, by: \.configTag).map { tag, group in
            func mean(_ value: KeyPath<EvalConfigMetrics, Double?>) -> Double? {
                EvalWeighted.mean(group.map { ($0[keyPath: value], $0.runs) })
            }
            return EvalConfigMetrics(
                configTag: tag, runs: group.reduce(0) { $0 + $1.runs },
                firstTryRate: mean(\.firstTryRate), reworkRate: mean(\.reworkRate),
                costPerApprovedUSD: mean(\.costPerApprovedUSD), medianMinutesToMerge: mean(\.medianMinutesToMerge)
            )
        }
        .sorted { ($0.runs, $0.label) > ($1.runs, $1.label) }
    }
}

enum EvalDateRange: Hashable, CaseIterable, Identifiable {
    case week
    case month
    case quarter
    case custom

    var id: Self { self }

    var title: String {
        switch self {
        case .week: "7 days"
        case .month: "30 days"
        case .quarter: "90 days"
        case .custom: "Custom"
        }
    }

    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .custom: nil
        }
    }

    func bounds(now: Date, custom: ClosedRange<Date>, calendar: Calendar = .current) -> ClosedRange<Date> {
        guard let days else { return custom }
        let since = calendar.date(byAdding: .day, value: -days, to: now) ?? now
        return since...now
    }
}

struct EvalMetricsQuery: Hashable, Sendable {
    var project: EvalProjectKey?
    var since: Date
    var until: Date
}
#endif
