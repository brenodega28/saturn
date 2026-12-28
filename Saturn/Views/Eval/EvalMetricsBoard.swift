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

typealias EvalHeadline = EvalMetricsSummary.Totals

extension EvalMetricsSummary.Totals {
    var approved: Int { outcomes.mergedFirstTry + outcomes.mergedAfterRework }
}

struct EvalMetricsBoard: Equatable {
    let machines: [EvalMachine]
    let projects: [EvalProjectRow]
    let weeks: [EvalWeekMetrics]
    let configs: [EvalConfigMetrics]
    let headline: EvalHeadline

    var isEmpty: Bool { projects.isEmpty }

    init(reports: [EvalMetrics], selection: EvalProjectKey? = nil) {
        let latest = Self.latestPerMachine(reports)
        let filter = EvalFilter(
            daemonID: selection?.daemonID, projectID: selection?.projectID, since: .distantPast, until: .distantFuture
        )
        let summary = EvalMetricsSummary(latest, filter: filter)
        machines = latest.filter { selection == nil || $0.machine.daemonID == selection?.daemonID }.map(\.machine)
        projects = summary.projects.map { EvalProjectRow(machine: $0.machine, metrics: $0.metrics) }
        weeks = summary.weeks
        configs = summary.configs
        headline = summary.totals
    }

    var options: [EvalProjectOption] {
        let multiple = Set(projects.map(\.machine.daemonID)).count > 1
        return projects.map { row in
            EvalProjectOption(key: row.key, title: multiple ? "\(row.machine.name) · \(row.metrics.name)" : row.metrics.name)
        }
    }

    static func latestPerMachine(_ reports: [EvalMetrics]) -> [EvalMetrics] {
        var latest: [String: EvalMetrics] = [:]
        for report in reports { latest[report.machine.daemonID] = report }
        return latest.values.sorted {
            ($0.machine.name, $0.machine.daemonID) < ($1.machine.name, $1.machine.daemonID)
        }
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
