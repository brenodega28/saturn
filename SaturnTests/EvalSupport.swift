#if DEBUG
import Foundation
import SaturnCore
@testable import Saturn

enum EvalSample {
    static let origin = Date(timeIntervalSince1970: 1_700_000_000)

    static func machine(_ id: String) -> EvalMachine {
        EvalMachine(daemonID: id, name: "Mac \(id)")
    }

    static func project(
        _ id: Int64, name: String = "p", runs: Int = 10, first: Double? = 0.5, rework: Double? = 0.2,
        cost: Double = 10, merged: Int = 4, reworked: Int = 1
    ) -> EvalProjectMetrics {
        EvalProjectMetrics(
            projectID: id, name: name, runs: runs,
            outcomes: EvalOutcomeCounts(mergedFirstTry: merged, mergedAfterRework: reworked, closed: 2, failed: 1),
            firstTryRate: first, reworkRate: rework, checkFailFirstRate: 0.1, sentBackRate: 0.3,
            costUSD: cost, costPerApprovedUSD: nil, medianMinutesToMerge: 20, userInterventions: 2
        )
    }

    static func week(_ offset: Int, runs: Int = 5, first: Double? = 0.5, cost: Double = 5, approved: Int = 2) -> EvalWeekMetrics {
        EvalWeekMetrics(
            start: origin.addingTimeInterval(Double(offset) * 604_800), runs: runs, approvedChanges: approved,
            firstTryRate: first, reworkRate: 0.1, checkFailFirstRate: 0.1, costUSD: cost, costPerApprovedUSD: nil
        )
    }

    static func config(_ tag: EvalConfigTag?, runs: Int = 4, first: Double? = 0.5) -> EvalConfigMetrics {
        EvalConfigMetrics(configTag: tag, runs: runs, firstTryRate: first, reworkRate: 0.1, costPerApprovedUSD: 3, medianMinutesToMerge: 15)
    }

    static let tag = EvalConfigTag(saturnVersion: "1.2.0", promptHash: "abcdef0123456789", models: [:])

    static func report(
        _ machine: EvalMachine, projects: [EvalProjectMetrics], weeks: [EvalWeekMetrics] = [],
        configs: [EvalConfigMetrics] = []
    ) -> EvalMetrics {
        EvalMetrics(
            machine: machine, since: origin, until: origin.addingTimeInterval(86_400), projects: projects,
            byConfig: configs, weeks: weeks
        )
    }

    static func cases() -> [EvalCaseSummary] {
        [
            EvalCaseSummary(id: "r1", kind: .replay, title: "Replay one", baselineCostUSD: 1),
            EvalCaseSummary(id: "r2", kind: .replay, title: "Replay two", baselineCostUSD: 2),
            EvalCaseSummary(id: "b1", kind: .rubric, title: "Rubric one", baselineCostUSD: 4),
            EvalCaseSummary(id: "p1", kind: .plantedBug, title: "Planted one", baselineCostUSD: 8),
        ]
    }

    static func attempt(_ number: Int, _ status: EvalAttemptStatus, passed: Bool = false, score: Double? = nil, cost: Double = 1) -> EvalAttempt {
        EvalAttempt(attempt: number, status: status, passed: passed, score: score, costUSD: cost, minutes: 2)
    }

    static func run(
        _ id: String, state: EvalRunState = .finished, started: Double = 0, pass: Double? = 0.5,
        cost: Double = 3, results: [EvalCaseResult] = []
    ) -> EvalSuiteRun {
        EvalSuiteRun(
            runID: id, state: state, startedAt: origin.addingTimeInterval(started), endedAt: nil, configTag: nil,
            judgeModel: "judge", repeats: 1, cases: results,
            totals: EvalTotals(passRate: pass, meanRubricScore: 3, pinRecall: 0.5, pinPrecision: 0.5, costUSD: cost, judgeAgreement: 0.9)
        )
    }
}

@MainActor
final class StubEvalBackend: EvalBackend {
    var defaultVersion = "9.9"
    var defaultRepoPath = "/repo"
    var metricsQueries: [EvalMetricsQuery] = []
    var metricsResult: (EvalMetricsQuery) -> [EvalMetrics] = { _ in [] }
    var casesResult = EvalSample.cases()
    var estimateResult = EvalEstimate(estimatedUSD: 12.5, estimatedMinutes: 30)
    var estimateCalls: [(ids: [String], repeats: Int)] = []
    var startCalls: [(ids: [String], repeats: Int)] = []
    var cancelled: [String] = []
    var history: [EvalSuiteRun] = []
    var resultsQueue: [EvalSuiteRun] = []
    var resultsCalls = 0
    var exportCalls: [(runID: String, repoPath: String, version: String)] = []
    var startFails = false

    func metrics(_ query: EvalMetricsQuery) async throws -> [EvalMetrics] {
        metricsQueries.append(query)
        return metricsResult(query)
    }

    func suiteCases() async throws -> [EvalCaseSummary] { casesResult }

    func estimate(caseIDs: [String], repeats: Int) async throws -> EvalEstimate {
        estimateCalls.append((caseIDs, repeats))
        return estimateResult
    }

    func startRun(caseIDs: [String], repeats: Int) async throws -> String {
        if startFails { throw StubError.failed }
        startCalls.append((caseIDs, repeats))
        return "run-new"
    }

    func cancelRun(_ runID: String) async throws { cancelled.append(runID) }

    func runs() async throws -> [EvalSuiteRun] { history }

    func results(_ runID: String) async throws -> EvalSuiteRun {
        resultsCalls += 1
        if resultsQueue.count > 1 { return resultsQueue.removeFirst() }
        return resultsQueue[0]
    }

    func export(runID: String, repoPath: String, version: String) async throws -> EvalExportResult {
        exportCalls.append((runID, repoPath, version))
        return EvalExportResult(indexPath: "\(repoPath)/index.html", resultsPath: "\(repoPath)/r.html", versionsIndexPath: "\(repoPath)/v.html")
    }

    enum StubError: Error { case failed }
}
#endif
