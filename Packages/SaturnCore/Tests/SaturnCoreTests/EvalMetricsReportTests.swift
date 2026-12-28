import Foundation
import Testing
@testable import SaturnCore

@Suite struct EvalMetricsReportTests {
    static let since = EvalMetricsTests.day(11, 1, 0)
    static let until = EvalMetricsTests.day(12, 1, 0)
    static let tag = EvalConfigTag(saturnVersion: "2.0 <beta>", promptHash: "abcdef0123456789", models: ["builder": "opus", "Re<viewer>": "sonnet"])

    static func project(_ id: Int64, _ name: String, runs: Int, firstTry: Int, rework: Int, cost: Double, interventions: Int) -> EvalProjectMetrics {
        let merged = firstTry + rework
        return EvalProjectMetrics(
            projectID: id, name: name, runs: runs,
            outcomes: EvalOutcomeCounts(mergedFirstTry: firstTry, mergedAfterRework: rework, closed: 0, failed: runs - merged),
            firstTryRate: Double(firstTry) / Double(runs), reworkRate: merged == 0 ? nil : Double(rework) / Double(merged),
            checkFailFirstRate: 0.25, sentBackRate: 0.5, costUSD: cost, costPerApprovedUSD: merged == 0 ? nil : cost / Double(merged),
            medianMinutesToMerge: 42, userInterventions: interventions
        )
    }

    static func week(_ day: Int, runs: Int, rate: Double?) -> EvalWeekMetrics {
        EvalWeekMetrics(start: EvalMetricsTests.day(11, day, 0), runs: runs, approvedChanges: runs, firstTryRate: rate, reworkRate: 0.1, checkFailFirstRate: 0.2, costUSD: 1, costPerApprovedUSD: 1)
    }

    static let studio = EvalMetrics(
        machine: EvalMachine(daemonID: "studio-id", name: "Studio <M1>"), since: since, until: until,
        projects: [
            project(1, "Shop <script>alert(1)</script>", runs: 4, firstTry: 3, rework: 1, cost: 12.5, interventions: 7),
            project(2, "Docs & \"Notes\"", runs: 2, firstTry: 1, rework: 0, cost: 1.25, interventions: 1),
        ],
        byConfig: [
            EvalConfigMetrics(configTag: tag, runs: 4, firstTryRate: 0.75, reworkRate: 0.25, costPerApprovedUSD: 3.125, medianMinutesToMerge: 42),
            EvalConfigMetrics(configTag: nil, runs: 2, firstTryRate: 0.5, reworkRate: nil, costPerApprovedUSD: nil, medianMinutesToMerge: nil),
        ],
        weeks: [week(2, runs: 3, rate: 0.5), week(9, runs: 2, rate: 1), week(16, runs: 1, rate: nil)]
    )

    static let laptop = EvalMetrics(
        machine: EvalMachine(daemonID: "laptop-id", name: "Laptop"), since: since, until: until,
        projects: [project(9, "Laptop Only Project", runs: 10, firstTry: 2, rework: 0, cost: 99, interventions: 3)],
        byConfig: [EvalConfigMetrics(configTag: nil, runs: 10, firstTryRate: 0.2, reworkRate: 0, costPerApprovedUSD: 49.5, medianMinutesToMerge: 5)],
        weeks: [week(2, runs: 10, rate: 0.2)]
    )

    static func render(_ reports: [EvalMetrics] = [studio], _ filter: EvalFilter = EvalFilter(since: since, until: until)) -> String {
        EvalReportRenderer.metricsHTML(reports, filter: filter)
    }

    @Test func thePageShowsTotalsProjectsAndConfigs() {
        let html = Self.render()
        #expect(html.hasPrefix("<!doctype html>"))
        #expect(html.contains("Totals"))
        #expect(html.contains("<strong>6</strong>"))
        #expect(html.contains("<strong>67%</strong>"))
        #expect(html.contains("<strong>$13.75</strong>"))
        #expect(html.contains("<strong>8</strong>"))
        #expect(html.contains("$12.50"))
        #expect(html.contains("$3.12") || html.contains("$3.13"))
        #expect(html.contains("42 min"))
        #expect(html.contains("4 merged first try · 1 merged after rework · 0 closed · 1 failed · 2 projects"))
        #expect(html.contains("By project"))
        #expect(html.contains("By configuration"))
        #expect(html.contains(">untagged<"))
        #expect(html.contains("2.0 &lt;beta&gt; · abcdef01"))
        #expect(html.contains("<svg class=\"trend\""))
        #expect(html.components(separatedBy: "<polyline").count == 4)
    }

    @Test func theHeaderShowsTheWindowAndProjectName() {
        let local = Calendar.current
        let since = local.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let until = local.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23))!
        let html = Self.render([Self.studio], EvalFilter(projectID: 1, projectName: "Shop <script>alert(1)</script>", since: since, until: until))
        #expect(html.contains("2026-11-01"))
        #expect(html.contains("2026-12-01"))
        #expect(html.contains("1 project</p>"))
        #expect(html.contains("<title>Saturn metrics · Shop &lt;script&gt;alert(1)&lt;/script&gt;</title>"))
    }

    @Test func everyNameIsEscaped() {
        let html = Self.render([Self.studio, Self.laptop])
        #expect(!html.contains("<script"))
        #expect(!html.contains("Studio <M1>"))
        #expect(!html.contains("Re<viewer>"))
        #expect(html.contains("Shop &lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.contains("Docs &amp; &quot;Notes&quot;"))
        #expect(html.contains("Studio &lt;M1&gt;"))
        #expect(html.contains("Re&lt;viewer&gt;: sonnet"))
    }

    @Test func thePageIsSelfContainedAndFollowsTheSystemTheme() {
        let html = Self.render([Self.studio, Self.laptop])
        #expect(!html.lowercased().contains("http"))
        #expect(!html.contains("src="))
        #expect(!html.contains("<script"))
        #expect(!html.contains("<link"))
        #expect(!html.contains("url("))
        #expect(html.contains("<style>"))
        #expect(html.contains("@media (prefers-color-scheme: dark)"))
    }

    @Test func theDaemonFilterKeepsOneMachine() {
        let html = Self.render([Self.studio, Self.laptop], EvalFilter(daemonID: "laptop-id", since: Self.since, until: Self.until))
        #expect(html.contains("Laptop Only Project"))
        #expect(!html.contains("Shop"))
        #expect(html.contains("<strong>10</strong>"))
        #expect(html.contains("<strong>$99.00</strong>"))
    }

    @Test func theProjectFilterKeepsOneProject() {
        let html = Self.render([Self.studio, Self.laptop], EvalFilter(daemonID: "studio-id", projectID: 2, since: Self.since, until: Self.until))
        #expect(html.contains("Docs &amp; &quot;Notes&quot;"))
        #expect(!html.contains("Shop"))
        #expect(!html.contains("Laptop Only Project"))
        #expect(html.contains("<strong>$1.25</strong>"))
    }

    @Test func severalMachinesAddUpAndNameTheirMachine() {
        let summary = EvalMetricsSummary([Self.studio, Self.laptop], filter: EvalFilter(since: Self.since, until: Self.until))
        #expect(summary.totals.machines == 2)
        #expect(summary.totals.runs == 16)
        #expect(summary.totals.costUSD == 112.75)
        #expect(summary.totals.outcomes.mergedFirstTry == 6)
        #expect(summary.totals.userInterventions == 11)
        #expect(summary.configs.map(\.runs) == [4, 12])
        #expect(summary.configs.last?.configTag == nil)
        #expect(summary.weeks.map(\.runs) == [13, 2, 1])
        let html = Self.render([Self.studio, Self.laptop])
        #expect(html.contains("<small>Laptop</small>"))
        #expect(html.contains("<small>Studio &lt;M1&gt;</small>"))
    }

    @Test func anEmptyReportStillRenders() {
        let html = Self.render([])
        #expect(html.contains("No runs in this window."))
        #expect(html.contains("No weeks in this window."))
        #expect(html.contains("<strong>0</strong>"))
        #expect(html.contains("<strong>–</strong>"))
    }
}
