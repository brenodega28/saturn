import Foundation

public struct EvalVersionEntry: Sendable, Hashable {
    public var version: String
    public var run: EvalSuiteRun

    public init(version: String, run: EvalSuiteRun) {
        self.version = version
        self.run = run
    }
}

extension EvalReportRenderer {
    public static func suiteHTML(_ run: EvalSuiteRun, previous: EvalSuiteRun?) -> String {
        let headline = headlineCards(run.totals, previous: previous?.totals)
        let caseRows = run.cases.map { result in caseRow(result, previous: previous?.cases.first { $0.caseID == result.caseID }) }.joined(separator: "\n")
        let comparison = previous.map { "Compared with \(escape($0.runID)) from \(day($0.startedAt))." } ?? "No earlier run to compare with."
        return page(title: "Eval run \(run.runID)", body: """
        <header>
          <h1>Eval run <code>\(escape(run.runID))</code></h1>
          <p class="meta">\(escape(stateLabel(run.state))) · started \(day(run.startedAt))\(run.endedAt.map { " · took \(duration(from: run.startedAt, to: $0))" } ?? "") · \(run.repeats) attempt\(run.repeats == 1 ? "" : "s") per case · judge \(escape(run.judgeModel))</p>
          \(configLine(run.configTag))
          <p class="meta">\(comparison)</p>
        </header>
        <section class="cards">\(headline)</section>
        <section>
          <h2>Pass rate by case</h2>
          \(passChart(run.cases))
        </section>
        <section>
          <h2>Cases</h2>
          <table>
            <thead><tr><th>Case</th><th>Kind</th><th>Attempts</th><th>Pass</th><th>Score</th><th>Recall</th><th>Precision</th><th>Cost</th><th>Minutes</th></tr></thead>
            <tbody>
        \(caseRows)
            </tbody>
          </table>
        </section>
        """)
    }

    public static func versionsIndexHTML(_ entries: [EvalVersionEntry]) -> String {
        let sorted = entries.sorted { $0.run.startedAt > $1.run.startedAt }
        let rows = sorted.map { entry -> String in
            let totals = entry.run.totals
            return """
                  <tr><td><a href="\(escape(entry.version))/index.html">\(escape(entry.version))</a></td><td>\(day(entry.run.startedAt))</td><td>\(entry.run.cases.count)</td><td>\(percent(totals.passRate))</td><td>\(percent(totals.meanRubricScore))</td><td>\(percent(totals.pinRecall))</td><td>\(percent(totals.pinPrecision))</td><td>\(percent(totals.judgeAgreement))</td><td>\(dollars(totals.costUSD))</td></tr>
            """
        }.joined(separator: "\n")
        let empty = sorted.isEmpty ? "<p class=\"meta\">No eval runs exported yet.</p>" : ""
        return page(title: "Saturn eval results", body: """
        <header>
          <h1>Saturn eval results</h1>
          <p class="meta">\(sorted.count) version\(sorted.count == 1 ? "" : "s") exported.</p>
        </header>
        \(empty)
        <section>
          <h2>Pass rate over versions</h2>
          \(trendChart(sorted.reversed()))
        </section>
        <section>
          <table>
            <thead><tr><th>Version</th><th>Run</th><th>Cases</th><th>Pass rate</th><th>Rubric</th><th>Pin recall</th><th>Pin precision</th><th>Judge agreement</th><th>Cost</th></tr></thead>
            <tbody>
        \(rows)
            </tbody>
          </table>
        </section>
        """)
    }

    static func headlineCards(_ totals: EvalTotals, previous: EvalTotals?) -> String {
        [
            card("Pass rate", percent(totals.passRate), delta(totals.passRate, previous?.passRate)),
            card("Rubric score", percent(totals.meanRubricScore), delta(totals.meanRubricScore, previous?.meanRubricScore)),
            card("Pin recall", percent(totals.pinRecall), delta(totals.pinRecall, previous?.pinRecall)),
            card("Pin precision", percent(totals.pinPrecision), delta(totals.pinPrecision, previous?.pinPrecision)),
            card("Judge agreement", percent(totals.judgeAgreement), delta(totals.judgeAgreement, previous?.judgeAgreement)),
            card("Cost", dollars(totals.costUSD), costDelta(totals.costUSD, previous?.costUSD)),
        ].joined()
    }

    static func card(_ label: String, _ value: String, _ delta: String) -> String {
        "<div class=\"card\"><div class=\"label\">\(label)</div><div class=\"value\">\(value)</div>\(delta)</div>"
    }

    static func delta(_ value: Double?, _ previous: Double?) -> String {
        guard let value, let previous else { return "" }
        let points = ((value - previous) * 100).rounded()
        guard points != 0 else { return "<div class=\"delta same\">no change</div>" }
        let sign = points > 0 ? "+" : "−"
        return "<div class=\"delta \(points > 0 ? "up" : "down")\">\(sign)\(Int(abs(points))) pts</div>"
    }

    static func costDelta(_ value: Double, _ previous: Double?) -> String {
        guard let previous else { return "" }
        let change = value - previous
        guard abs(change) >= 0.005 else { return "<div class=\"delta same\">no change</div>" }
        return "<div class=\"delta \(change < 0 ? "up" : "down")\">\(change > 0 ? "+" : "−")\(dollars(abs(change)))</div>"
    }

    static func caseRow(_ result: EvalCaseResult, previous: EvalCaseResult?) -> String {
        let attempts = result.attempts
        let graded = attempts.filter { $0.status == .passed || $0.status == .failed }
        let pass = graded.isEmpty ? nil : Double(graded.filter(\.passed).count) / Double(graded.count)
        let previousGraded = previous?.attempts.filter { $0.status == .passed || $0.status == .failed } ?? []
        let previousPass = previousGraded.isEmpty ? nil : Double(previousGraded.filter(\.passed).count) / Double(previousGraded.count)
        let chips = attempts.map { attempt -> String in
            let note = [attempt.failure.map(failureLabel), attempt.detail].compactMap(\.self).joined(separator: ": ")
            return "<span class=\"chip \(attempt.status.rawValue)\" title=\"\(escape(note))\">\(attempt.attempt)</span>"
        }.joined()
        let failures = attempts.compactMap { attempt -> String? in
            guard let failure = attempt.failure else { return nil }
            let detail = attempt.detail.map { ": \(escape(String($0.prefix(300))))" } ?? ""
            return "<li>Attempt \(attempt.attempt): \(failureLabel(failure))\(detail)</li>"
        }.joined()
        let criteria = attempts.flatMap(\.criteria)
        let criteriaList = criteria.isEmpty ? "" : "<ul class=\"criteria\">" + Dictionary(grouping: criteria, by: \.name).sorted { $0.key < $1.key }.map { name, scores in
            let mean = scores.reduce(0) { $0 + $1.score } / Double(scores.count)
            return "<li>\(escape(name)): \(String(format: "%.1f", mean)) / \(String(format: "%.0f", scores[0].maxScore))</li>"
        }.joined() + "</ul>"
        let details = failures.isEmpty ? "" : "<ul class=\"failures\">\(failures)</ul>"
        return """
                  <tr><td><strong>\(escape(result.title))</strong><div class="id">\(escape(result.caseID))</div>\(criteriaList)\(details)</td><td>\(kindLabel(result.kind))</td><td>\(chips)</td><td>\(percent(pass))\(delta(pass, previousPass))</td><td>\(percent(mean(attempts.compactMap(\.score))))</td><td>\(percent(mean(attempts.compactMap(\.recall))))</td><td>\(percent(mean(attempts.compactMap(\.precision))))</td><td>\(dollars(attempts.reduce(0) { $0 + $1.costUSD }))</td><td>\(String(format: "%.1f", attempts.reduce(0) { $0 + $1.minutes }))</td></tr>
        """
    }

    static func passChart(_ cases: [EvalCaseResult]) -> String {
        guard !cases.isEmpty else { return "<p class=\"meta\">No cases.</p>" }
        let rowHeight = 22
        let labelWidth = 240
        let barWidth = 360
        let height = cases.count * rowHeight + 8
        let bars = cases.enumerated().map { index, result in
            let graded = result.attempts.filter { $0.status == .passed || $0.status == .failed }
            let rate = graded.isEmpty ? 0 : Double(graded.filter(\.passed).count) / Double(graded.count)
            let y = index * rowHeight + 4
            let width = Int((Double(barWidth) * rate).rounded())
            return """
            <text x="0" y="\(y + 14)" class="axis">\(escape(String(result.caseID.prefix(32))))</text><rect x="\(labelWidth)" y="\(y + 2)" width="\(barWidth)" height="14" rx="3" class="track"/><rect x="\(labelWidth)" y="\(y + 2)" width="\(width)" height="14" rx="3" class="bar"/><text x="\(labelWidth + barWidth + 8)" y="\(y + 14)" class="axis">\(graded.isEmpty ? "—" : percent(rate))</text>
            """
        }.joined()
        return "<svg class=\"chart\" viewBox=\"0 0 \(labelWidth + barWidth + 60) \(height)\" role=\"img\" aria-label=\"Pass rate by case\">\(bars)</svg>"
    }

    static func trendChart(_ entries: [EvalVersionEntry]) -> String {
        let points = entries.compactMap { entry in entry.run.totals.passRate.map { (entry.version, $0) } }
        guard points.count >= 2 else { return "<p class=\"meta\">The trend appears once two versions have a pass rate.</p>" }
        let width = 600.0
        let height = 140.0
        let step = width / Double(points.count - 1)
        let coordinates = points.enumerated().map { index, point in
            (x: 20 + Double(index) * step * (width - 40) / width, y: 10 + (1 - point.1) * (height - 40), label: point.0, value: point.1)
        }
        let line = coordinates.map { String(format: "%.1f,%.1f", $0.x, $0.y) }.joined(separator: " ")
        let dots = coordinates.map { point -> String in
            String(format: "<circle cx=\"%.1f\" cy=\"%.1f\" r=\"3.5\" class=\"dot\"><title>%@ %@</title></circle><text x=\"%.1f\" y=\"%.1f\" class=\"axis\" text-anchor=\"middle\">%@</text>",
                   point.x, point.y, escape(point.label), percent(point.value), point.x, height - 6, escape(String(point.label.prefix(12))))
        }.joined()
        return "<svg class=\"chart\" viewBox=\"0 0 \(Int(width)) \(Int(height))\" role=\"img\" aria-label=\"Pass rate over versions\"><polyline points=\"\(line)\" class=\"line\"/>\(dots)</svg>"
    }

    static func configLine(_ tag: EvalConfigTag?) -> String {
        guard let tag else { return "" }
        let models = tag.models.sorted { $0.key < $1.key }.map { "\(escape($0.key)) \(escape($0.value))" }.joined(separator: ", ")
        return "<p class=\"meta\">Saturn \(escape(tag.saturnVersion)) · prompts <code>\(escape(String(tag.promptHash.prefix(12))))</code>\(models.isEmpty ? "" : " · \(models)")</p>"
    }

    static func page(title: String, body: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        :root { --bg: #ffffff; --fg: #1d1d1f; --muted: #6e6e73; --line: #e5e5ea; --card: #f5f5f7; --accent: #5856d6; --pass: #248a3d; --fail: #d70015; --queued: #8e8e93; --track: #e5e5ea; }
        @media (prefers-color-scheme: dark) { :root { --bg: #1c1c1e; --fg: #f5f5f7; --muted: #98989d; --line: #38383a; --card: #2c2c2e; --accent: #7d7aff; --pass: #30d158; --fail: #ff453a; --queued: #8e8e93; --track: #3a3a3c; } }
        * { box-sizing: border-box; }
        body { margin: 0; padding: 32px 16px; background: var(--bg); color: var(--fg); font: 14px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
        main { max-width: 1080px; margin: 0 auto; }
        h1 { font-size: 24px; margin: 0 0 4px; }
        h2 { font-size: 16px; margin: 32px 0 12px; }
        code { font: 12px ui-monospace, SFMono-Regular, Menlo, monospace; }
        a { color: var(--accent); }
        .meta { color: var(--muted); margin: 2px 0; }
        .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; margin-top: 24px; }
        .card { background: var(--card); border-radius: 10px; padding: 12px 14px; }
        .label { color: var(--muted); font-size: 12px; }
        .value { font-size: 22px; font-weight: 600; font-variant-numeric: tabular-nums; }
        .delta { font-size: 12px; font-variant-numeric: tabular-nums; }
        .delta.up { color: var(--pass); }
        .delta.down { color: var(--fail); }
        .delta.same { color: var(--muted); }
        table { width: 100%; border-collapse: collapse; }
        th, td { text-align: left; padding: 8px 6px; border-bottom: 1px solid var(--line); vertical-align: top; font-variant-numeric: tabular-nums; }
        th { color: var(--muted); font-weight: 500; font-size: 12px; }
        .id { color: var(--muted); font-size: 12px; }
        .chip { display: inline-block; min-width: 20px; padding: 0 6px; margin: 0 3px 3px 0; border-radius: 10px; color: #fff; font-size: 12px; text-align: center; }
        .chip.passed { background: var(--pass); }
        .chip.failed { background: var(--fail); }
        .chip.queued, .chip.running, .chip.cancelled { background: var(--queued); }
        ul.failures, ul.criteria { margin: 4px 0 0; padding-left: 18px; color: var(--muted); font-size: 12px; }
        .chart { width: 100%; max-width: 720px; height: auto; }
        .axis { fill: var(--muted); font-size: 11px; }
        .track { fill: var(--track); }
        .bar { fill: var(--accent); }
        .line { fill: none; stroke: var(--accent); stroke-width: 2; }
        .dot { fill: var(--accent); }
        @media (max-width: 640px) { th:nth-child(n+5), td:nth-child(n+5) { display: none; } }
        </style>
        </head>
        <body>
        <main>
        \(body)
        </main>
        </body>
        </html>
        """
    }

    static func stateLabel(_ state: EvalRunState) -> String {
        switch state {
        case .running: "Running"
        case .finished: "Finished"
        case .cancelled: "Cancelled"
        case .failed: "Failed"
        }
    }

    static func kindLabel(_ kind: EvalCaseKind) -> String {
        switch kind {
        case .replay: "Replay"
        case .rubric: "Rubric"
        case .plantedBug: "Planted bug"
        }
    }

    static func failureLabel(_ failure: EvalFailure) -> String {
        switch failure {
        case .unansweredQuestion: "Unanswered question"
        case .timeout: "Timed out"
        case .hiddenTestsFailed: "Hidden tests failed"
        case .checkFailed: "Check failed"
        case .diffOutsideExpectedPaths: "Changed files outside the expected paths"
        case .pipelineFailed: "Pipeline failed"
        case .setupFailed: "Setup failed"
        case .judgeFailed: "Judge failed"
        case .cancelled: "Cancelled"
        }
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int((value * 100).rounded()))%"
    }

    static func dollars(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        return formatter.string(from: date)
    }

    static func duration(from start: Date, to end: Date) -> String {
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
