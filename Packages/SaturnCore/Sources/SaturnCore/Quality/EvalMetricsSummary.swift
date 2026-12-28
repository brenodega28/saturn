import Foundation

public struct EvalMetricsSummary: Sendable, Hashable {
    public struct ProjectRow: Sendable, Hashable, Identifiable {
        public var machine: EvalMachine
        public var metrics: EvalProjectMetrics

        public var id: String { "\(machine.daemonID)/\(metrics.projectID)" }
    }

    public struct Totals: Sendable, Hashable {
        public var machines: Int
        public var projects: Int
        public var runs: Int
        public var outcomes: EvalOutcomeCounts
        public var firstTryRate: Double?
        public var reworkRate: Double?
        public var checkFailFirstRate: Double?
        public var sentBackRate: Double?
        public var costUSD: Double
        public var costPerApprovedUSD: Double?
        public var medianMinutesToMerge: Double?
        public var userInterventions: Int
    }

    public var filter: EvalFilter
    public var projects: [ProjectRow]
    public var configs: [EvalConfigMetrics]
    public var weeks: [EvalWeekMetrics]
    public var totals: Totals

    public init(_ reports: [EvalMetrics], filter: EvalFilter) {
        self.filter = filter
        let machines = reports.filter { filter.daemonID == nil || $0.machine.daemonID == filter.daemonID }
        let projects = machines.flatMap { report in
            report.projects
                .filter { filter.projectID == nil || $0.projectID == filter.projectID }
                .map { ProjectRow(machine: report.machine, metrics: $0) }
        }
        self.projects = projects.sorted { ($0.metrics.name.lowercased(), $0.machine.name, $0.metrics.projectID) < ($1.metrics.name.lowercased(), $1.machine.name, $1.metrics.projectID) }
        self.configs = Self.mergedConfigs(machines.flatMap(\.byConfig))
        self.weeks = Self.mergedWeeks(machines.flatMap(\.weeks))
        self.totals = Self.totals(projects.map(\.metrics), machines: Set(machines.map(\.machine.daemonID)).count)
    }

    static func totals(_ rows: [EvalProjectMetrics], machines: Int) -> Totals {
        var outcomes = EvalOutcomeCounts()
        for row in rows {
            outcomes.mergedFirstTry += row.outcomes.mergedFirstTry
            outcomes.mergedAfterRework += row.outcomes.mergedAfterRework
            outcomes.closed += row.outcomes.closed
            outcomes.failed += row.outcomes.failed
        }
        let merged = outcomes.mergedFirstTry + outcomes.mergedAfterRework
        let decided = merged + outcomes.closed + outcomes.failed
        let cost = rows.reduce(0) { $0 + $1.costUSD }
        return Totals(
            machines: machines, projects: rows.count, runs: rows.reduce(0) { $0 + $1.runs }, outcomes: outcomes,
            firstTryRate: EvalRunSummary.rate(outcomes.mergedFirstTry, decided),
            reworkRate: EvalRunSummary.rate(outcomes.mergedAfterRework, merged),
            checkFailFirstRate: weighted(rows.map { ($0.checkFailFirstRate, $0.runs) }),
            sentBackRate: weighted(rows.map { ($0.sentBackRate, $0.runs) }),
            costUSD: cost, costPerApprovedUSD: merged == 0 ? nil : cost / Double(merged),
            medianMinutesToMerge: weighted(rows.map { ($0.medianMinutesToMerge, $0.outcomes.mergedFirstTry + $0.outcomes.mergedAfterRework) }),
            userInterventions: rows.reduce(0) { $0 + $1.userInterventions }
        )
    }

    static func mergedConfigs(_ rows: [EvalConfigMetrics]) -> [EvalConfigMetrics] {
        Dictionary(grouping: rows, by: \.configTag).map { tag, group in
            guard group.count > 1 else { return group[0] }
            return EvalConfigMetrics(
                configTag: tag, runs: group.reduce(0) { $0 + $1.runs },
                firstTryRate: weighted(group.map { ($0.firstTryRate, $0.runs) }),
                reworkRate: weighted(group.map { ($0.reworkRate, $0.runs) }),
                costPerApprovedUSD: weighted(group.map { ($0.costPerApprovedUSD, $0.runs) }),
                medianMinutesToMerge: weighted(group.map { ($0.medianMinutesToMerge, $0.runs) })
            )
        }.sorted(by: AppDatabase.configOrder)
    }

    static func mergedWeeks(_ rows: [EvalWeekMetrics]) -> [EvalWeekMetrics] {
        Dictionary(grouping: rows, by: \.start).map { start, group in
            guard group.count > 1 else { return group[0] }
            let cost = group.reduce(0) { $0 + $1.costUSD }
            let approved = group.reduce(0) { $0 + $1.approvedChanges }
            return EvalWeekMetrics(
                start: start, runs: group.reduce(0) { $0 + $1.runs }, approvedChanges: approved,
                firstTryRate: weighted(group.map { ($0.firstTryRate, $0.runs) }),
                reworkRate: weighted(group.map { ($0.reworkRate, $0.runs) }),
                checkFailFirstRate: weighted(group.map { ($0.checkFailFirstRate, $0.runs) }),
                costUSD: cost, costPerApprovedUSD: approved == 0 ? nil : cost / Double(approved)
            )
        }.sorted { $0.start < $1.start }
    }

    static func weighted(_ values: [(Double?, Int)]) -> Double? {
        let present = values.compactMap { value, weight in value.map { ($0, max(weight, 1)) } }
        guard !present.isEmpty else { return nil }
        let total = present.reduce(0) { $0 + $1.1 }
        return present.reduce(0) { $0 + $1.0 * Double($1.1) } / Double(total)
    }
}
