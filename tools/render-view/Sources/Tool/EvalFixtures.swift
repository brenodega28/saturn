import SaturnCore
import SaturnUI
import SwiftUI

@MainActor
final class EvalPreviewBackend: EvalBackend {
    var defaultVersion: String { "1.5.0" }
    var defaultRepoPath: String { "/Users/dev/code/saturn" }
    func metrics(_ query: EvalMetricsQuery) async throws -> [EvalMetrics] { EvalSample.reports }
    func suiteCases() async throws -> [EvalCaseSummary] { EvalSample.cases }
    func estimate(caseIDs: [String], repeats: Int) async throws -> EvalEstimate { EvalSample.estimate }
    func startRun(caseIDs: [String], repeats: Int) async throws -> String { "run-3" }
    func cancelRun(_ runID: String) async throws {}
    func runs() async throws -> [EvalSuiteRun] { EvalSample.history }
    func results(_ runID: String) async throws -> EvalSuiteRun { EvalSample.running }
    func export(runID: String, repoPath: String, version: String) async throws -> EvalExportResult {
        EvalExportResult(
            indexPath: "\(repoPath)/docs/evals/\(version)/index.html", resultsPath: "\(repoPath)/docs/evals/\(version)/results.json",
            versionsIndexPath: "\(repoPath)/docs/evals/index.html"
        )
    }
}

enum EvalSample {
    static let end = Date(timeIntervalSince1970: 1_798_000_000)
    static let week: TimeInterval = 7 * 86_400

    static let tagA = EvalConfigTag(saturnVersion: "1.4.0", promptHash: "a1b2c3d4e5f6", models: ["builder": "sonnet", "checker": "haiku"])
    static let tagB = EvalConfigTag(saturnVersion: "1.5.0", promptHash: "e5f6a7b8c9d0", models: ["builder": "opus", "checker": "sonnet"])

    static func weeks(_ rates: [(Double, Double)], runs: Int) -> [EvalWeekMetrics] {
        rates.enumerated().map { index, rate in
            EvalWeekMetrics(
                start: end.addingTimeInterval(-week * Double(rates.count - index)), runs: runs + index, approvedChanges: runs - 2 + index,
                firstTryRate: rate.0, reworkRate: rate.1, checkFailFirstRate: 0.2, costUSD: 38 + Double(index) * 3,
                costPerApprovedUSD: 2.6 - Double(index) * 0.05
            )
        }
    }

    static let reports = [
        EvalMetrics(
            machine: EvalMachine(daemonID: "mac", name: "This Mac"), since: end.addingTimeInterval(-week * 8), until: end,
            projects: [
                EvalProjectMetrics(
                    projectID: 1, name: "Saturn", runs: 64, outcomes: EvalOutcomeCounts(mergedFirstTry: 38, mergedAfterRework: 17, closed: 5, failed: 4),
                    firstTryRate: 0.594, reworkRate: 0.266, checkFailFirstRate: 0.21, sentBackRate: 0.12, costUSD: 171.4,
                    costPerApprovedUSD: 3.12, medianMinutesToMerge: 41, userInterventions: 9
                ),
                EvalProjectMetrics(
                    projectID: 2, name: "api", runs: 22, outcomes: EvalOutcomeCounts(mergedFirstTry: 11, mergedAfterRework: 7, closed: 3, failed: 1),
                    firstTryRate: 0.5, reworkRate: 0.318, checkFailFirstRate: 0.27, sentBackRate: 0.18, costUSD: 47.8,
                    costPerApprovedUSD: 2.66, medianMinutesToMerge: 55, userInterventions: 4
                ),
            ],
            byConfig: [
                EvalConfigMetrics(configTag: tagB, runs: 41, firstTryRate: 0.634, reworkRate: 0.22, costPerApprovedUSD: 3.4, medianMinutesToMerge: 36),
                EvalConfigMetrics(configTag: tagA, runs: 33, firstTryRate: 0.515, reworkRate: 0.3, costPerApprovedUSD: 2.4, medianMinutesToMerge: 52),
                EvalConfigMetrics(configTag: nil, runs: 12, firstTryRate: 0.42, reworkRate: 0.33, costPerApprovedUSD: 2.9, medianMinutesToMerge: 61),
            ],
            weeks: weeks([(0.42, 0.33), (0.48, 0.3), (0.5, 0.31), (0.55, 0.27), (0.52, 0.28), (0.6, 0.24), (0.63, 0.22), (0.66, 0.2)], runs: 8)
        ),
        EvalMetrics(
            machine: EvalMachine(daemonID: "mini", name: "build-mini"), since: end.addingTimeInterval(-week * 8), until: end,
            projects: [
                EvalProjectMetrics(
                    projectID: 7, name: "web", runs: 18, outcomes: EvalOutcomeCounts(mergedFirstTry: 12, mergedAfterRework: 4, closed: 1, failed: 1),
                    firstTryRate: 0.667, reworkRate: 0.222, checkFailFirstRate: 0.15, sentBackRate: 0.08, costUSD: 31.2,
                    costPerApprovedUSD: 1.95, medianMinutesToMerge: 33, userInterventions: 2
                ),
            ],
            byConfig: [EvalConfigMetrics(configTag: tagB, runs: 18, firstTryRate: 0.667, reworkRate: 0.222, costPerApprovedUSD: 1.95, medianMinutesToMerge: 33)],
            weeks: weeks([(0.5, 0.3), (0.55, 0.25), (0.6, 0.25), (0.7, 0.2), (0.66, 0.2), (0.7, 0.18), (0.72, 0.2), (0.75, 0.15)], runs: 2)
        ),
    ]

    static let cases = [
        EvalCaseSummary(id: "replay-healthz", kind: .replay, title: "Healthz endpoint", baselineCostUSD: 1.8),
        EvalCaseSummary(id: "replay-merge-queue", kind: .replay, title: "Merge queue progress", baselineCostUSD: 3.2),
        EvalCaseSummary(id: "replay-usage-copy", kind: .replay, title: "Usage page copy", baselineCostUSD: 0.9),
        EvalCaseSummary(id: "rubric-spec-quality", kind: .rubric, title: "Spec quality for a vague request", baselineCostUSD: 0.7),
        EvalCaseSummary(id: "rubric-commander-questions", kind: .rubric, title: "Commander asks useful questions", baselineCostUSD: 0.5),
        EvalCaseSummary(id: "bug-off-by-one", kind: .plantedBug, title: "Off-by-one in pagination", baselineCostUSD: 1.1),
        EvalCaseSummary(id: "bug-missing-auth", kind: .plantedBug, title: "Missing auth check on delete", baselineCostUSD: 1.3),
        EvalCaseSummary(id: "bug-race", kind: .plantedBug, title: "Race in merge queue", baselineCostUSD: 1.6),
    ]

    static let estimate = EvalEstimate(estimatedUSD: 16.4, estimatedMinutes: 74)

    static func run(_ id: String, daysAgo: Double, pass: [Double], score: Double, recall: Double, precision: Double, agreement: Double) -> EvalSuiteRun {
        let results = [
            EvalCaseResult(caseID: "replay-healthz", kind: .replay, title: "Healthz endpoint", attempts: [
                EvalAttempt(attempt: 1, status: .passed, passed: true, costUSD: 1.9, minutes: 11),
                EvalAttempt(attempt: 2, status: pass[0] > 0.5 ? .passed : .failed, passed: pass[0] > 0.5, costUSD: 2.1, minutes: 13, failure: pass[0] > 0.5 ? nil : .hiddenTestsFailed),
            ]),
            EvalCaseResult(caseID: "replay-merge-queue", kind: .replay, title: "Merge queue progress", attempts: [
                EvalAttempt(attempt: 1, status: pass[1] > 0.5 ? .passed : .failed, passed: pass[1] > 0.5, costUSD: 3.6, minutes: 22, failure: pass[1] > 0.5 ? nil : .unansweredQuestion),
                EvalAttempt(attempt: 2, status: .failed, passed: false, costUSD: 2.4, minutes: 30, failure: .timeout),
            ]),
            EvalCaseResult(caseID: "rubric-spec-quality", kind: .rubric, title: "Spec quality for a vague request", attempts: [
                EvalAttempt(attempt: 1, status: .passed, passed: true, score: score, criteria: [EvalCriterionScore(name: "Testable criteria", score: 2, maxScore: 2)], costUSD: 0.8, minutes: 3),
                EvalAttempt(attempt: 2, status: .passed, passed: true, score: score - 0.2, costUSD: 0.7, minutes: 3),
            ]),
            EvalCaseResult(caseID: "bug-off-by-one", kind: .plantedBug, title: "Off-by-one in pagination", attempts: [
                EvalAttempt(attempt: 1, status: .passed, passed: true, recall: recall, precision: precision, costUSD: 1.2, minutes: 8),
                EvalAttempt(attempt: 2, status: .passed, passed: true, recall: recall, precision: precision - 0.1, costUSD: 1.3, minutes: 9),
            ]),
        ]
        let rate = Double(results.flatMap(\.attempts).filter(\.passed).count) / Double(results.flatMap(\.attempts).count)
        return EvalSuiteRun(
            runID: id, state: .finished, startedAt: EvalSample.end.addingTimeInterval(-86_400 * daysAgo), endedAt: EvalSample.end.addingTimeInterval(-86_400 * daysAgo + 3_600),
            configTag: tagB, judgeModel: "sonnet", repeats: 2, cases: results,
            totals: EvalTotals(passRate: rate, meanRubricScore: score - 0.1, pinRecall: recall, pinPrecision: precision, costUSD: results.flatMap(\.attempts).reduce(0) { $0 + $1.costUSD }, judgeAgreement: agreement)
        )
    }

    static let latest = run("run-2", daysAgo: 1, pass: [1, 1], score: 1.7, recall: 0.88, precision: 0.8, agreement: 0.9)
    static let earlier = run("run-1", daysAgo: 6, pass: [0, 0], score: 1.4, recall: 0.75, precision: 0.82, agreement: 0.85)
    static let history = [latest, earlier]

    static let running = EvalSuiteRun(
        runID: "run-3", state: .running, startedAt: end, endedAt: nil, configTag: tagB, judgeModel: "sonnet", repeats: 2,
        cases: [
            EvalCaseResult(caseID: "replay-healthz", kind: .replay, title: "Healthz endpoint", attempts: [
                EvalAttempt(attempt: 1, status: .passed, passed: true, costUSD: 1.9, minutes: 11),
                EvalAttempt(attempt: 2, status: .running, costUSD: 0.6),
            ]),
            EvalCaseResult(caseID: "replay-merge-queue", kind: .replay, title: "Merge queue progress", attempts: [
                EvalAttempt(attempt: 1, status: .queued), EvalAttempt(attempt: 2, status: .queued),
            ]),
            EvalCaseResult(caseID: "bug-off-by-one", kind: .plantedBug, title: "Off-by-one in pagination", attempts: [
                EvalAttempt(attempt: 1, status: .failed, failure: .checkFailed), EvalAttempt(attempt: 2, status: .queued),
            ]),
        ],
        totals: EvalTotals(costUSD: 2.5)
    )
}

@MainActor
enum EvalFixtures {
    static let size = CGSize(width: 980, height: 1180)

    static func page(_ tab: EvalTab, suite: EvalSuiteModel) -> some View {
        let backend = EvalPreviewBackend()
        let now = EvalSample.end
        let metrics = EvalMetricsModel(backend: backend, now: { now }, reports: EvalSample.reports)
        return EvalPage(metrics: metrics, suite: suite, tab: tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Tokens.window)
    }

    static func suite(phase: EvalSuiteModel.Phase = .idle, history: [EvalSuiteRun] = EvalSample.history, live: EvalSuiteRun? = nil) -> EvalSuiteModel {
        let selected = Set(EvalSample.cases.prefix(5).map(\.id) + ["bug-off-by-one"])
        return EvalSuiteModel(backend: EvalPreviewBackend(), cases: EvalSample.cases, selected: selected, history: history, phase: phase, liveRun: live)
    }

    static let all = [
        ViewFixture(view: "EvalPage", name: "metrics", size: size) {
            page(.metrics, suite: suite())
        },
        ViewFixture(view: "EvalPage", name: "suite", size: size) {
            page(.suite, suite: suite())
        },
        ViewFixture(view: "EvalPage", name: "running", size: CGSize(width: 980, height: 900)) {
            page(.suite, suite: suite(phase: .running("run-3"), live: EvalSample.running))
        },
        ViewFixture(view: "EvalEstimateSheet", name: "default", size: CGSize(width: 500, height: 260)) {
            EvalEstimateSheet(estimate: EvalSample.estimate, caseCount: 6, repeats: 2, confirm: {}, cancel: {})
        },
    ]
}
