#if DEBUG
import Foundation
import Testing
import SaturnCore
@testable import Saturn

struct EvalMetricsBoardTests {
    let alpha = EvalSample.machine("a")
    let beta = EvalSample.machine("b")

    @Test func totalsSumCountsInsteadOfAveragingRates() {
        let reports = [
            EvalSample.report(alpha, projects: [EvalSample.project(1, runs: 10, first: 0.8, cost: 10, merged: 4, reworked: 1)]),
            EvalSample.report(beta, projects: [EvalSample.project(1, runs: 30, first: 0.4, cost: 20, merged: 6, reworked: 4)]),
        ]
        let board = EvalMetricsBoard(reports: reports)
        #expect(board.projects.count == 2)
        #expect(board.headline.runs == 40)
        #expect(board.headline.costUSD == 30)
        #expect(abs((board.headline.firstTryRate ?? 0) - 10.0 / 21.0) < 1e-9)
        #expect(board.headline.approved == 15)
        #expect(board.headline.costPerApprovedUSD == 2)
        #expect(board.options.map(\.title).first?.contains("Mac a") == true)
    }

    @Test func sameProjectIDOnTwoMachinesStaysSeparate() {
        let reports = [
            EvalSample.report(alpha, projects: [EvalSample.project(1, name: "x")]),
            EvalSample.report(beta, projects: [EvalSample.project(1, name: "x")]),
        ]
        let board = EvalMetricsBoard(reports: reports)
        #expect(Set(board.projects.map(\.id)).count == 2)
    }

    @Test func selectionNarrowsEverythingToOneProject() {
        let reports = [
            EvalSample.report(alpha, projects: [EvalSample.project(1, runs: 10), EvalSample.project(2, runs: 5)], weeks: [EvalSample.week(0, runs: 7)]),
            EvalSample.report(beta, projects: [EvalSample.project(1, runs: 30)], weeks: [EvalSample.week(0, runs: 9)]),
        ]
        let key = EvalProjectKey(daemonID: "a", projectID: 2)
        let board = EvalMetricsBoard(reports: reports, selection: key)
        #expect(board.projects.map(\.key) == [key])
        #expect(board.headline.runs == 5)
        #expect(board.weeks.map(\.runs) == [7])
        #expect(board.machines.map(\.daemonID) == ["a"])
    }

    @Test func laterReportFromSameMachineReplacesEarlier() {
        let reports = [
            EvalSample.report(alpha, projects: [EvalSample.project(1, runs: 3)]),
            EvalSample.report(alpha, projects: [EvalSample.project(1, runs: 8)]),
        ]
        #expect(EvalMetricsBoard(reports: reports).headline.runs == 8)
    }

    @Test func weeksMergeByStartDateInOrder() {
        let reports = [
            EvalSample.report(alpha, projects: [], weeks: [EvalSample.week(1, runs: 2, cost: 4, approved: 2), EvalSample.week(0, runs: 1)]),
            EvalSample.report(beta, projects: [], weeks: [EvalSample.week(1, runs: 6, cost: 8, approved: 2)]),
        ]
        let weeks = EvalMetricsBoard(reports: reports).weeks
        #expect(weeks.count == 2)
        #expect(weeks[0].start < weeks[1].start)
        #expect(weeks[1].runs == 8)
        #expect(weeks[1].costPerApprovedUSD == 3)
    }

    @Test func configsMergeByTagAndLabelUntagged() {
        let reports = [
            EvalSample.report(alpha, projects: [], configs: [EvalSample.config(EvalSample.tag, runs: 2, first: 1), EvalSample.config(nil, runs: 1)]),
            EvalSample.report(beta, projects: [], configs: [EvalSample.config(EvalSample.tag, runs: 2, first: 0)]),
        ]
        let configs = EvalMetricsBoard(reports: reports).configs
        #expect(configs.count == 2)
        let tagged = configs.first { $0.configTag != nil }
        #expect(tagged?.runs == 4)
        #expect(tagged?.firstTryRate == 0.5)
        #expect(tagged?.label == "1.2.0 · abcdef01")
        #expect(configs.first { $0.configTag == nil }?.label == "untagged")
    }

    @Test func emptyReportsGiveEmptyBoard() {
        let board = EvalMetricsBoard(reports: [])
        #expect(board.isEmpty)
        #expect(board.headline.firstTryRate == nil)
        #expect(board.headline.costPerApprovedUSD == nil)
    }

    @Test func dateRangeBoundsCountBackFromNow() {
        let now = EvalSample.origin
        let custom = now.addingTimeInterval(-10)...now
        let calendar = Calendar(identifier: .gregorian)
        let month = EvalDateRange.month.bounds(now: now, custom: custom, calendar: calendar)
        #expect(month.upperBound == now)
        #expect(Int(now.timeIntervalSince(month.lowerBound) / 86_400) == 30)
        #expect(EvalDateRange.custom.bounds(now: now, custom: custom, calendar: calendar) == custom)
        #expect(EvalDateRange.week.days == 7)
        #expect(EvalDateRange.quarter.days == 90)
    }
}

struct EvalSuiteLogicTests {
    @Test func selectionTogglesAndSelectsByKind() {
        var selection = EvalCaseSelection(cases: EvalSample.cases())
        #expect(selection.groups.map(\.kind) == [.replay, .rubric, .plantedBug])
        selection.toggle("r1")
        #expect(selection.state(of: .replay) == .some)
        selection.selectAll(kind: .replay)
        #expect(selection.state(of: .replay) == .all)
        #expect(selection.selectedIDs == ["r1", "r2"])
        selection.selectNone(kind: .replay)
        #expect(selection.isEmpty)
        selection.selectAll()
        #expect(selection.selectedIDs.count == 4)
        #expect(selection.baselineCostUSD == 15)
        selection.selectNone()
        #expect(selection.state(of: .rubric) == .none)
    }

    @Test func rollupCountsOnlyFinishedAttemptsForPassRate() {
        let result = EvalCaseResult(caseID: "r1", kind: .replay, title: "T", attempts: [
            EvalSample.attempt(1, .passed, passed: true, score: 4, cost: 1),
            EvalSample.attempt(2, .failed, score: 2, cost: 2),
            EvalSample.attempt(3, .running, cost: 0.5),
            EvalSample.attempt(4, .queued),
        ])
        let rollup = EvalCaseRollup(result)
        #expect(rollup.passRate == 0.5)
        #expect(rollup.score == 3)
        #expect(rollup.costUSD == 3.5 + 1)
        #expect(rollup.isRunning)
    }

    @Test func rollupWithNoFinishedAttemptsHasNoPassRate() {
        let rollup = EvalCaseRollup(EvalCaseResult(caseID: "x", kind: .rubric, title: "T", attempts: [EvalSample.attempt(1, .queued)]))
        #expect(rollup.passRate == nil)
        #expect(rollup.score == nil)
    }

    @Test func previousRunIsLatestFinishedEarlierRun() {
        let history = [
            EvalSample.run("old", started: 10),
            EvalSample.run("mid", started: 20),
            EvalSample.run("live", state: .running, started: 25),
            EvalSample.run("now", started: 30),
            EvalSample.run("future", started: 40),
        ]
        let current = history[3]
        #expect(EvalRunComparison.previous(of: current, in: history)?.runID == "mid")
        #expect(EvalRunComparison.previous(of: history[0], in: history) == nil)
    }

    @Test func comparisonComputesTotalsAndCaseDeltas() {
        let before = EvalSample.run("a", started: 0, pass: 0.5, cost: 2, results: [
            EvalCaseResult(caseID: "r1", kind: .replay, title: "One", attempts: [EvalSample.attempt(1, .failed)]),
        ])
        let after = EvalSample.run("b", started: 10, pass: 0.75, cost: 3, results: [
            EvalCaseResult(caseID: "r1", kind: .replay, title: "One", attempts: [EvalSample.attempt(1, .passed, passed: true)]),
            EvalCaseResult(caseID: "r2", kind: .replay, title: "Two", attempts: [EvalSample.attempt(1, .passed, passed: true)]),
        ])
        let comparison = EvalRunComparison(current: after, previous: before)
        let pass = comparison.totals.first { $0.label == "Pass rate" }
        #expect(pass?.change == 0.25)
        #expect(pass?.improved == true)
        let cost = comparison.totals.first { $0.label == "Cost" }
        #expect(cost?.improved == false)
        #expect(comparison.cases.first { $0.caseID == "r1" }?.change == 1)
        #expect(comparison.cases.first { $0.caseID == "r2" }?.previous == nil)
        #expect(comparison.cases.first { $0.caseID == "r2" }?.change == nil)
    }

    @Test func formattingHandlesMissingValues() {
        #expect(EvalFormat.percent(nil) == "–")
        #expect(EvalFormat.percent(0.5) == "50%")
        #expect(EvalFormat.minutes(30) == "30 min")
        #expect(EvalFormat.minutes(120).hasSuffix(" h"))
        let delta = EvalMetricDelta(label: "Pass rate", unit: .percent, current: 0.75, previous: 0.5, lowerIsBetter: false)
        #expect(EvalFormat.signed(delta) == "+25 pts")
    }
}

@MainActor
struct EvalMetricsModelTests {
    @Test func loadFetchesAndKeepsAllKnownProjectsWhileFiltered() async {
        let backend = StubEvalBackend()
        let machine = EvalSample.machine("a")
        backend.metricsResult = { query in
            let all = [EvalSample.project(1, name: "one"), EvalSample.project(2, name: "two")]
            let shown = all.filter { query.project == nil || $0.projectID == query.project?.projectID }
            return [EvalSample.report(machine, projects: shown)]
        }
        let model = EvalMetricsModel(backend: backend)
        await model.load()
        #expect(model.knownProjects.count == 2)
        model.project = EvalProjectKey(daemonID: "a", projectID: 2)
        await model.load()
        #expect(model.board.projects.count == 1)
        #expect(model.knownProjects.count == 2)
        #expect(model.filter.projectID == 2)
        #expect(model.filter.daemonID == "a")
        #expect(backend.metricsQueries.last?.project?.projectID == 2)
    }

    @Test func changingRangeChangesQueryBounds() {
        let now = EvalSample.origin
        let model = EvalMetricsModel(backend: StubEvalBackend(), now: { now })
        let monthQuery = model.query
        model.range = .week
        #expect(model.query != monthQuery)
        #expect(Int(now.timeIntervalSince(model.since) / 86_400) == 7)
        #expect(model.until == now)
    }

    @Test func customRangeIsOrdered() {
        let model = EvalMetricsModel(backend: StubEvalBackend(), now: { EvalSample.origin })
        let early = EvalSample.origin.addingTimeInterval(-1_000)
        model.chooseCustomRange(since: EvalSample.origin, until: early)
        #expect(model.range == .custom)
        #expect(model.since == early)
        #expect(model.until == EvalSample.origin)
    }

    @Test func exportUsesCurrentFilterReports() async {
        let backend = StubEvalBackend()
        backend.metricsResult = { _ in [EvalSample.report(EvalSample.machine("a"), projects: [EvalSample.project(1)])] }
        let model = EvalMetricsModel(backend: backend)
        await model.load()
        #expect(model.exportHTML.contains("<"))
    }

    @Test func exportIsTheRenderedReportForTheChosenProject() async {
        let backend = StubEvalBackend()
        let projects = [EvalSample.project(1, name: "one"), EvalSample.project(2, name: "two")]
        let report = EvalSample.report(EvalSample.machine("a"), projects: projects, weeks: [EvalSample.week(0)], configs: [EvalSample.config(EvalSample.tag)])
        backend.metricsResult = { _ in [report] }
        let model = EvalMetricsModel(backend: backend, now: { EvalSample.origin })
        await model.load()
        #expect(model.exportHTML == EvalReportRenderer.metricsHTML([report], filter: model.filter))
        #expect(model.exportHTML.contains("one") && model.exportHTML.contains("two"))

        model.project = EvalProjectKey(daemonID: "a", projectID: 2)
        #expect(model.filter.projectName == "two")
        #expect(model.exportHTML == EvalReportRenderer.metricsHTML([report], filter: model.filter))
        #expect(model.exportHTML.contains("two"))
    }

    @Test func exportWithoutReportsIsStillTheRenderedPage() {
        let model = EvalMetricsModel(backend: StubEvalBackend(), now: { EvalSample.origin })
        #expect(model.exportHTML == EvalReportRenderer.metricsHTML([], filter: model.filter))
        #expect(model.exportHTML.contains("<main>"))
    }

    @Test func failedLoadSurfacesError() async {
        let backend = StubEvalBackend()
        backend.metricsResult = { _ in [] }
        let model = EvalMetricsModel(backend: ThrowingMetricsBackend())
        await model.load()
        #expect(model.errorMessage != nil)
        #expect(!model.isLoading)
        _ = backend
    }
}

@MainActor
final class ThrowingMetricsBackend: EvalBackend {
    var defaultVersion = ""
    var defaultRepoPath = ""
    struct Failure: Error {}
    func metrics(_ query: EvalMetricsQuery) async throws -> [EvalMetrics] { throw Failure() }
    func suiteCases() async throws -> [EvalCaseSummary] { [] }
    func estimate(caseIDs: [String], repeats: Int) async throws -> EvalEstimate { throw Failure() }
    func startRun(caseIDs: [String], repeats: Int) async throws -> String { throw Failure() }
    func cancelRun(_ runID: String) async throws {}
    func runs() async throws -> [EvalSuiteRun] { [] }
    func results(_ runID: String) async throws -> EvalSuiteRun { throw Failure() }
    func export(runID: String, repoPath: String, version: String) async throws -> EvalExportResult { throw Failure() }
}

@MainActor
struct EvalSuiteModelTests {
    func model(_ backend: StubEvalBackend, selected: Set<String> = ["r1", "b1"]) -> EvalSuiteModel {
        EvalSuiteModel(backend: backend, pollInterval: .milliseconds(5), cases: EvalSample.cases(), selected: selected)
    }

    @Test func estimateComesBeforeAnythingStarts() async {
        let backend = StubEvalBackend()
        let model = model(backend)
        model.repeats = 3
        await model.requestEstimate()
        #expect(model.estimate == EvalEstimate(estimatedUSD: 12.5, estimatedMinutes: 30))
        #expect(backend.estimateCalls.first?.ids == ["r1", "b1"])
        #expect(backend.estimateCalls.first?.repeats == 3)
        #expect(backend.startCalls.isEmpty)
    }

    @Test func dismissingEstimateStartsNothing() async {
        let backend = StubEvalBackend()
        let model = model(backend)
        await model.requestEstimate()
        model.dismissEstimate()
        #expect(model.phase == .idle)
        #expect(backend.startCalls.isEmpty)
    }

    @Test func emptySelectionCannotRun() async {
        let backend = StubEvalBackend()
        let model = model(backend, selected: [])
        #expect(!model.canRun)
        await model.requestEstimate()
        #expect(backend.estimateCalls.isEmpty)
    }

    @Test func confirmWithoutEstimateDoesNothing() async {
        let backend = StubEvalBackend()
        let model = model(backend)
        await model.confirmRun()
        #expect(backend.startCalls.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test func confirmStartsThenPollsUntilFinished() async {
        let backend = StubEvalBackend()
        let live = EvalSample.run("run-new", state: .running, started: 100)
        let done = EvalSample.run("run-new", state: .finished, started: 100, pass: 1)
        backend.resultsQueue = [live, live, done]
        backend.history = [done, EvalSample.run("prev", started: 0)]
        let model = model(backend)
        await model.requestEstimate()
        await model.confirmRun()
        #expect(backend.startCalls.count == 1)
        #expect(model.activeRunID == "run-new")
        for _ in 0..<400 where model.phase != .idle { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.phase == .idle)
        #expect(backend.resultsCalls >= 3)
        #expect(model.displayedRun?.runID == "run-new")
        #expect(model.liveRun == nil)
        #expect(model.comparison?.previous.runID == "prev")
    }

    @Test func progressEventRefreshesWithoutWaitingForPoll() async {
        let backend = StubEvalBackend()
        let live = EvalSample.run("run-new", state: .running, started: 100)
        let done = EvalSample.run("run-new", state: .finished, started: 100)
        backend.resultsQueue = [live, done]
        backend.history = [done]
        let model = EvalSuiteModel(backend: backend, pollInterval: .seconds(60), cases: EvalSample.cases(), selected: ["r1"])
        await model.requestEstimate()
        await model.confirmRun()
        for _ in 0..<400 where model.liveRun == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(backend.resultsCalls == 1)
        model.receive(EvalProgress(runID: "other", caseID: "r1", attempt: 1, status: .running, costUSD: 0))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(backend.resultsCalls == 1)
        model.receive(EvalProgress(runID: "run-new", caseID: "r1", attempt: 1, status: .passed, costUSD: 1))
        for _ in 0..<400 where model.phase != .idle { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.phase == .idle)
        #expect(backend.resultsCalls == 2)
    }

    @Test func failedStartReturnsToIdleWithError() async {
        let backend = StubEvalBackend()
        backend.startFails = true
        let model = model(backend)
        await model.requestEstimate()
        await model.confirmRun()
        #expect(model.phase == .idle)
        #expect(model.errorMessage != nil)
    }

    @Test func cancelSendsRunID() async {
        let backend = StubEvalBackend()
        let live = EvalSample.run("run-new", state: .running)
        backend.resultsQueue = [live]
        let model = model(backend)
        await model.requestEstimate()
        await model.confirmRun()
        await model.cancel()
        #expect(backend.cancelled == ["run-new"])
        model.stopPolling()
    }

    @Test func loadHistoryResumesPollingARunningRun() async {
        let backend = StubEvalBackend()
        let live = EvalSample.run("busy", state: .running, started: 5)
        backend.history = [live]
        backend.resultsQueue = [live]
        let model = model(backend)
        await model.loadHistory()
        #expect(model.activeRunID == "busy")
        model.stopPolling()
        #expect(model.phase == .idle)
    }

    @Test func exportPassesDefaultsAndRecordsPaths() async {
        let backend = StubEvalBackend()
        backend.history = [EvalSample.run("done")]
        let model = model(backend)
        await model.loadHistory()
        #expect(model.exportVersion == "9.9")
        #expect(model.exportRepoPath == "/repo")
        await model.export()
        #expect(backend.exportCalls.first?.runID == "done")
        #expect(backend.exportCalls.first?.version == "9.9")
        #expect(model.exported?.indexPath == "/repo/index.html")
    }

    @Test func suiteHTMLIsTheRenderedRunComparedWithTheOneBefore() throws {
        let before = EvalSample.run("before", started: 0)
        let after = EvalSample.run("after", started: 10, pass: 0.75)
        let model = EvalSuiteModel(backend: StubEvalBackend(), history: [after, before])
        let html = try #require(model.suiteHTML())
        #expect(html == EvalReportRenderer.suiteHTML(after, previous: before))
        #expect(html.contains("Compared with before"))

        model.viewedRunID = "before"
        let first = try #require(model.suiteHTML())
        #expect(first == EvalReportRenderer.suiteHTML(before, previous: nil))
        #expect(first.contains("No earlier run to compare with."))
    }

    @Test func suiteHTMLOfARunningRunHasNoComparison() {
        let before = EvalSample.run("before", started: 0)
        let live = EvalSample.run("live", state: .running, started: 10)
        let model = EvalSuiteModel(backend: StubEvalBackend(), history: [before], phase: .running("live"), liveRun: live)
        #expect(model.suiteHTML() == EvalReportRenderer.suiteHTML(live, previous: nil))
    }

    @Test func suiteHTMLNeedsARun() {
        #expect(EvalSuiteModel(backend: StubEvalBackend()).suiteHTML() == nil)
    }

    @Test func loadCasesDropsSelectionsThatNoLongerExist() async {
        let backend = StubEvalBackend()
        let model = model(backend, selected: ["r1", "gone"])
        await model.loadCases()
        #expect(model.selection.selected == ["r1"])
    }
}
#endif
