import Foundation
import GRDB

public struct QualityWeek: Sendable, Hashable, Identifiable {
    public var start: Date
    public var approvedChanges = 0
    public var changeSizes: [Int] = []
    public var approvalMinutes: [Double] = []
    public var checkRuns = 0
    public var checkRunsFailingFirst = 0
    public var checkRetries = 0
    public var approvals = 0
    public var sentBack = 0
    public var reworkedRuns = 0
    public var finishedRuns = 0
    public var duplicationWarnings = 0
    public var complexityWarnings = 0
    public var costUSD: Double = 0
    public var failingChecks: [String: Int] = [:]
    public var rulesAdded = 0

    public var id: Date { start }

    public var medianChangeSize: Int? { Self.median(changeSizes.map(Double.init)).map { Int($0.rounded()) } }
    public var medianApprovalMinutes: Double? { Self.median(approvalMinutes) }
    public var checkFailureRate: Double? { checkRuns == 0 ? nil : Double(checkRunsFailingFirst) / Double(checkRuns) }
    public var reworkRate: Double? { finishedRuns == 0 ? nil : Double(reworkedRuns) / Double(finishedRuns) }
    public var costPerApprovedChange: Double? { approvedChanges == 0 ? nil : costUSD / Double(approvedChanges) }
    public var mostFailingCheck: String? { failingChecks.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}

public struct QualityReport: Sendable, Hashable {
    public var weeks: [QualityWeek]

    public init(weeks: [QualityWeek]) {
        self.weeks = weeks
    }

    public var current: QualityWeek? { weeks.last }

    public var total: QualityWeek {
        weeks.reduce(into: QualityWeek(start: weeks.first?.start ?? .now)) { total, week in
            total.approvedChanges += week.approvedChanges
            total.changeSizes += week.changeSizes
            total.approvalMinutes += week.approvalMinutes
            total.checkRuns += week.checkRuns
            total.checkRunsFailingFirst += week.checkRunsFailingFirst
            total.checkRetries += week.checkRetries
            total.approvals += week.approvals
            total.sentBack += week.sentBack
            total.reworkedRuns += week.reworkedRuns
            total.finishedRuns += week.finishedRuns
            total.duplicationWarnings += week.duplicationWarnings
            total.complexityWarnings += week.complexityWarnings
            total.costUSD += week.costUSD
            total.rulesAdded += week.rulesAdded
            total.failingChecks.merge(week.failingChecks, uniquingKeysWith: +)
        }
    }
}

extension AppDatabase {
    public func qualityReport(projectIds: [Int64], weeks count: Int = 8, now: Date = .now, calendar: Calendar = .current) throws -> QualityReport {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              let first = calendar.date(byAdding: .weekOfYear, value: -(count - 1), to: thisWeek) else { return QualityReport(weeks: []) }
        var weeks = (0..<count).compactMap { offset in calendar.date(byAdding: .weekOfYear, value: offset, to: first).map { QualityWeek(start: $0) } }
        guard !projectIds.isEmpty, !weeks.isEmpty else { return QualityReport(weeks: weeks) }
        func bucket(_ date: Date?) -> Int? {
            guard let date, date >= first, let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return nil }
            return weeks.firstIndex { $0.start == start }
        }

        let (runs, steps, items, corrections) = try writer.read { db -> ([Run], [RunStep], [ChatRequest], [Correction]) in
            var runs: [Run] = []
            var items: [ChatRequest] = []
            var corrections: [Correction] = []
            for chunk in Self.chunkedIDs(projectIds) {
                runs += try Run
                    .filter(chunk.contains(Column("projectId")))
                    .filter(Column("endedAt") == nil || Column("endedAt") >= first || Column("startedAt") >= first)
                    .fetchAll(db)
                items += try ChatRequest
                    .filter(chunk.contains(Column("projectId")))
                    .filter(Column("kind") == ChatRequestKind.approval.rawValue)
                    .filter(Column("status") == ChatRequestState.answered.rawValue)
                    .filter(Column("resolvedAt") >= first)
                    .fetchAll(db)
                corrections += try Correction
                    .filter(chunk.contains(Column("projectId")))
                    .filter(Column("encodedAt") >= first)
                    .fetchAll(db)
            }
            let runIds = runs.compactMap(\.id)
            var steps: [RunStep] = []
            for chunk in Self.chunkedIDs(runIds) {
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                steps += try RunStep.fetchAll(db, sql: """
                    SELECT id, runId, stepId, iteration, status, outcome, output, NULL AS input, costUSD, startedAt, endedAt
                    FROM runStep WHERE runId IN (\(placeholders))
                    """, arguments: StatementArguments(chunk))
            }
            return (runs, steps, items, corrections)
        }
        let stepsByRun = Dictionary(grouping: steps, by: \.runId)
        let decoder = JSONDecoder()
        var pipelineCache: [String: DeliveryPipeline] = [:]
        func pipeline(for run: Run) -> DeliveryPipeline {
            if let cached = pipelineCache[run.workflowSnapshot] { return cached }
            let resolved = RunEngine.pipeline(for: run, crew: nil)
            pipelineCache[run.workflowSnapshot] = resolved
            return resolved
        }
        func output(_ step: RunStep) -> StepOutput? {
            guard let text = step.output, !text.isEmpty else { return nil }
            return try? decoder.decode(StepOutput.self, from: Data(text.utf8))
        }

        for run in runs {
            guard let id = run.id else { continue }
            let pipeline = pipeline(for: run)
            let runSteps = stepsByRun[id] ?? []
            if [.succeeded, .failed, .cancelled].contains(run.status), let index = bucket(run.endedAt) {
                weeks[index].finishedRuns += 1
                let reworked = runSteps.contains { $0.outcome == StepOutcome.changesRequested && pipeline.step($0.stepId)?.kind == .approve }
                if reworked { weeks[index].reworkedRuns += 1 }
                if run.status == .succeeded {
                    weeks[index].approvedChanges += 1
                    weeks[index].costUSD += run.costUSD
                    if let lines = run.linesChanged { weeks[index].changeSizes.append(lines) }
                }
            }
            for step in runSteps {
                guard let index = bucket(step.endedAt ?? step.startedAt) else { continue }
                let stepOutput = output(step)
                if let reports = stepOutput?.checks, !reports.isEmpty, [.succeeded, .failed].contains(step.status) {
                    let rounds = reports.map(\.round).max() ?? 1
                    weeks[index].checkRuns += 1
                    if rounds > 1 || step.status == .failed { weeks[index].checkRunsFailingFirst += 1 }
                    weeks[index].checkRetries += max(0, rounds - 1)
                    for result in reports.flatMap(\.results) where !result.passed {
                        weeks[index].failingChecks[result.name, default: 0] += 1
                    }
                    if step.status == .failed {
                        for name in failingCheckNames(in: stepOutput?.summary) { weeks[index].failingChecks[name, default: 0] += 1 }
                    }
                }
                if let warnings = stepOutput?.gates?.warnings {
                    weeks[index].duplicationWarnings += warnings.count { $0.kind == .duplication }
                    weeks[index].complexityWarnings += warnings.count { $0.kind == .complexity }
                }
                if pipeline.step(step.stepId)?.kind == .approve, step.status == .succeeded {
                    weeks[index].approvals += 1
                    if step.outcome == StepOutcome.changesRequested { weeks[index].sentBack += 1 }
                }
            }
        }
        for item in items where item.status == .answered {
            guard let resolved = item.resolvedAt, let index = bucket(resolved) else { continue }
            weeks[index].approvalMinutes.append(resolved.timeIntervalSince(item.createdAt) / 60)
        }
        for correction in corrections {
            if let index = bucket(correction.encodedAt) { weeks[index].rulesAdded += 1 }
        }
        return QualityReport(weeks: weeks)
    }

    static func chunkedIDs(_ ids: [Int64], size: Int = 900) -> [[Int64]] {
        guard !ids.isEmpty else { return [] }
        return stride(from: 0, to: ids.count, by: size).map { Array(ids[$0..<min($0 + size, ids.count)]) }
    }

    private func failingCheckNames(in summary: String?) -> [String] {
        guard let summary else { return [] }
        return summary.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("## ") else { return nil }
            return line.split(separator: ":").dropFirst().first.map { String($0).trimmingCharacters(in: .whitespaces).components(separatedBy: " failed").first ?? "" }
        }.filter { !$0.isEmpty }
    }
}
