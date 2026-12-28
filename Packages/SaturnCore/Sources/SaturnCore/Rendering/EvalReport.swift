import Foundation

extension EvalReportRenderer {
    public static func metricsHTML(_ reports: [EvalMetrics], filter: EvalFilter) -> String {
        let summary = EvalMetricsSummary(reports, filter: filter)
        let showsMachine = Set(summary.projects.map(\.machine.daemonID)).count > 1
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title(filter)))</title>
        <style>\(MetricsPage.css)</style>
        </head>
        <body>
        <main>
        <header>
        <h1>\(escape(title(filter)))</h1>
        <p class="window">\(escape(MetricsPage.day(filter.since))) – \(escape(MetricsPage.day(filter.until)))</p>
        </header>
        \(totalsSection(summary.totals))
        \(trendSection(summary.weeks))
        \(projectsSection(summary.projects, showsMachine: showsMachine))
        \(configsSection(summary.configs))
        </main>
        </body>
        </html>
        """
    }

    static func title(_ filter: EvalFilter) -> String {
        guard let name = filter.projectName, !name.isEmpty else { return "Saturn metrics" }
        return "Saturn metrics · \(name)"
    }

    static func totalsSection(_ totals: EvalMetricsSummary.Totals) -> String {
        let tiles: [(String, String)] = [
            ("Runs", "\(totals.runs)"),
            ("Merged first try", MetricsPage.percent(totals.firstTryRate)),
            ("Rework rate", MetricsPage.percent(totals.reworkRate)),
            ("Checks failing first", MetricsPage.percent(totals.checkFailFirstRate)),
            ("Sent back", MetricsPage.percent(totals.sentBackRate)),
            ("Cost", MetricsPage.dollars(totals.costUSD)),
            ("Cost per approved change", MetricsPage.dollars(totals.costPerApprovedUSD)),
            ("Median time to merge", MetricsPage.minutes(totals.medianMinutesToMerge)),
            ("Your interventions", "\(totals.userInterventions)"),
        ]
        let outcomes = totals.outcomes
        return """
        <section class="totals">
        <h2>Totals</h2>
        <div class="tiles">\(tiles.map { "<div class=\"tile\"><span>\(escape($0.0))</span><strong>\(escape($0.1))</strong></div>" }.joined())</div>
        <p class="outcomes">\(outcomes.mergedFirstTry) merged first try · \(outcomes.mergedAfterRework) merged after rework · \(outcomes.closed) closed · \(outcomes.failed) failed · \(totals.projects) \(totals.projects == 1 ? "project" : "projects")</p>
        </section>
        """
    }

    static func projectsSection(_ rows: [EvalMetricsSummary.ProjectRow], showsMachine: Bool) -> String {
        let body = rows.map { row in
            let metrics = row.metrics
            let name = showsMachine ? "\(escape(metrics.name)) <small>\(escape(row.machine.name))</small>" : escape(metrics.name)
            return "<tr><th scope=\"row\">\(name)</th>" + [
                "\(metrics.runs)",
                MetricsPage.percent(metrics.firstTryRate),
                MetricsPage.percent(metrics.reworkRate),
                MetricsPage.percent(metrics.checkFailFirstRate),
                MetricsPage.percent(metrics.sentBackRate),
                MetricsPage.dollars(metrics.costUSD),
                MetricsPage.dollars(metrics.costPerApprovedUSD),
                MetricsPage.minutes(metrics.medianMinutesToMerge),
                "\(metrics.userInterventions)",
            ].map { "<td>\(escape($0))</td>" }.joined() + "</tr>"
        }
        let header = ["Project", "Runs", "First try", "Rework", "Checks fail first", "Sent back", "Cost", "Per approved", "Median to merge", "Interventions"]
        return table("By project", header: header, rows: body, empty: "No runs in this window.")
    }

    static func configsSection(_ rows: [EvalConfigMetrics]) -> String {
        let body = rows.map { row in
            "<tr><th scope=\"row\">\(escape(row.label))\(modelsLine(row.configTag))</th>" + [
                "\(row.runs)",
                MetricsPage.percent(row.firstTryRate),
                MetricsPage.percent(row.reworkRate),
                MetricsPage.dollars(row.costPerApprovedUSD),
                MetricsPage.minutes(row.medianMinutesToMerge),
            ].map { "<td>\(escape($0))</td>" }.joined() + "</tr>"
        }
        let header = ["Configuration", "Runs", "First try", "Rework", "Per approved", "Median to merge"]
        return table("By configuration", header: header, rows: body, empty: "No configurations recorded.")
    }

    static func modelsLine(_ tag: EvalConfigTag?) -> String {
        guard let tag, !tag.models.isEmpty else { return "" }
        let models = tag.models.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        return " <small>\(escape(models))</small>"
    }

    static func table(_ title: String, header: [String], rows: [String], empty: String) -> String {
        guard !rows.isEmpty else { return "<section><h2>\(escape(title))</h2><p class=\"empty\">\(escape(empty))</p></section>" }
        return """
        <section>
        <h2>\(escape(title))</h2>
        <div class="scroll"><table>
        <thead><tr>\(header.map { "<th scope=\"col\">\(escape($0))</th>" }.joined())</tr></thead>
        <tbody>\(rows.joined(separator: "\n"))</tbody>
        </table></div>
        </section>
        """
    }

    static func trendSection(_ weeks: [EvalWeekMetrics]) -> String {
        guard !weeks.isEmpty else { return "<section><h2>Weekly trend</h2><p class=\"empty\">No weeks in this window.</p></section>" }
        return """
        <section>
        <h2>Weekly trend</h2>
        \(trendChart(weeks))
        <p class="legend"><span class="key first"></span>Merged first try <span class="key rework"></span>Rework rate <span class="key checks"></span>Checks failing first</p>
        </section>
        """
    }

    static func trendChart(_ weeks: [EvalWeekMetrics]) -> String {
        let width = 640.0, height = 200.0, inset = 28.0
        let step = weeks.count > 1 ? (width - inset * 2) / Double(weeks.count - 1) : 0
        func x(_ index: Int) -> Double { weeks.count > 1 ? inset + Double(index) * step : width / 2 }
        func y(_ rate: Double) -> Double { height - inset - rate * (height - inset * 2) }
        func series(_ name: String, _ value: (EvalWeekMetrics) -> Double?) -> String {
            let points = weeks.enumerated().compactMap { index, week in value(week).map { (x(index), y($0)) } }
            guard !points.isEmpty else { return "" }
            let line = points.map { "\(MetricsPage.coordinate($0.0)),\(MetricsPage.coordinate($0.1))" }.joined(separator: " ")
            let dots = points.map { "<circle class=\"\(name)\" cx=\"\(MetricsPage.coordinate($0.0))\" cy=\"\(MetricsPage.coordinate($0.1))\" r=\"3\"/>" }.joined()
            return "<polyline class=\"\(name)\" points=\"\(line)\"/>\(dots)"
        }
        let grid = [0.0, 0.5, 1.0].map { rate in
            "<line class=\"grid\" x1=\"\(inset)\" x2=\"\(width - inset)\" y1=\"\(MetricsPage.coordinate(y(rate)))\" y2=\"\(MetricsPage.coordinate(y(rate)))\"/><text x=\"2\" y=\"\(MetricsPage.coordinate(y(rate) + 4))\">\(Int(rate * 100))%</text>"
        }.joined()
        let labels = weeks.enumerated().filter { index, _ in weeks.count <= 8 || index % max(weeks.count / 8, 1) == 0 }.map { index, week in
            "<text class=\"week\" x=\"\(MetricsPage.coordinate(x(index)))\" y=\"\(height - 6)\">\(escape(MetricsPage.shortDay(week.start)))</text>"
        }.joined()
        return """
        <svg class="trend" viewBox="0 0 \(Int(width)) \(Int(height))" role="img" aria-label="Weekly first-try, rework and check failure rates">\(grid)\(series("first", \.firstTryRate))\(series("rework", \.reworkRate))\(series("checks", \.checkFailFirstRate))\(labels)</svg>
        """
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

enum MetricsPage {
    static func percent(_ rate: Double?) -> String {
        guard let rate else { return "–" }
        return "\(Int((rate * 100).rounded()))%"
    }

    static func dollars(_ amount: Double?) -> String {
        guard let amount else { return "–" }
        return String(format: "$%.2f", amount)
    }

    static func minutes(_ value: Double?) -> String {
        guard let value else { return "–" }
        if value < 60 { return "\(Int(value.rounded())) min" }
        return String(format: "%.1f h", value / 60)
    }

    static func coordinate(_ value: Double) -> String { String(format: "%.1f", value) }

    static func day(_ date: Date) -> String { format(date, "yyyy-MM-dd") }

    static func shortDay(_ date: Date) -> String { format(date, "MMM d") }

    static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    static let css = """
    :root{color-scheme:light dark;--bg:#ffffff;--fg:#1d1d1f;--muted:#6e6e73;--line:#d2d2d7;--tile:#f5f5f7;--first:#2e7d32;--rework:#c77700;--checks:#c62828}
    @media (prefers-color-scheme: dark){:root{--bg:#1c1c1e;--fg:#f5f5f7;--muted:#a1a1a6;--line:#3a3a3c;--tile:#2c2c2e;--first:#66bb6a;--rework:#ffb74d;--checks:#ef5350}}
    *{box-sizing:border-box}
    body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.45 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif}
    main{max-width:960px;margin:0 auto;padding:24px 16px 48px}
    h1{font-size:22px;margin:0}
    h2{font-size:16px;margin:28px 0 10px}
    .window,.outcomes,.empty,.legend,small{color:var(--muted)}
    small{display:block;font-weight:400;font-size:12px}
    .tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px}
    .tile{background:var(--tile);border-radius:8px;padding:10px 12px}
    .tile span{display:block;color:var(--muted);font-size:12px}
    .tile strong{font-size:20px;font-variant-numeric:tabular-nums}
    .scroll{overflow-x:auto}
    table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}
    th,td{padding:6px 8px;border-bottom:1px solid var(--line);text-align:right;white-space:nowrap}
    th[scope=row],thead th:first-child{text-align:left;white-space:normal}
    thead th{color:var(--muted);font-weight:500;font-size:12px}
    .trend{width:100%;height:auto}
    .trend .grid{stroke:var(--line);stroke-width:1}
    .trend text{fill:var(--muted);font-size:10px}
    .trend .week{text-anchor:middle}
    .trend polyline{fill:none;stroke-width:2}
    polyline.first{stroke:var(--first)} circle.first{fill:var(--first)}
    polyline.rework{stroke:var(--rework)} circle.rework{fill:var(--rework)}
    polyline.checks{stroke:var(--checks)} circle.checks{fill:var(--checks)}
    .key{display:inline-block;width:10px;height:10px;border-radius:2px;margin:0 4px 0 12px}
    .key.first{background:var(--first)} .key.rework{background:var(--rework)} .key.checks{background:var(--checks)}
    """
}
