#if DEBUG
import SaturnCore
import SaturnUI
import SwiftUI

struct EvalResultsView: View {
    let run: EvalSuiteRun
    let comparison: EvalRunComparison?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            totals
            if let comparison { comparisonCard(comparison) }
            caseTable
        }
    }

    private var totals: some View {
        let totals = run.totals
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
            EvalStatTile(title: "Pass rate", value: EvalFormat.percent(totals.passRate), detail: "\(run.cases.count) cases × \(run.repeats)")
            EvalStatTile(title: "Rubric score", value: EvalFormat.score(totals.meanRubricScore), detail: "judge: \(run.judgeModel)")
            EvalStatTile(title: "Pin recall", value: EvalFormat.percent(totals.pinRecall))
            EvalStatTile(title: "Pin precision", value: EvalFormat.percent(totals.pinPrecision))
            EvalStatTile(title: "Judge agreement", value: EvalFormat.percent(totals.judgeAgreement), detail: "vs labelled examples")
            EvalStatTile(title: "Cost", value: EvalFormat.dollars(totals.costUSD))
        }
    }

    private func comparisonCard(_ comparison: EvalRunComparison) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            EvalSectionTitle("Compared with the previous run") {
                Text(comparison.previous.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 11.5)).foregroundStyle(Tokens.text3)
            }
            ForEach(comparison.totals) { delta in
                HStack {
                    Text(delta.label).frame(maxWidth: .infinity, alignment: .leading)
                    Text(format(delta.previous, delta.unit)).foregroundStyle(Tokens.text2).frame(width: 70, alignment: .trailing)
                    Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(Tokens.text3)
                    Text(format(delta.current, delta.unit)).frame(width: 70, alignment: .trailing)
                    Text(EvalFormat.signed(delta))
                        .foregroundStyle(color(delta.improved))
                        .frame(width: 80, alignment: .trailing)
                }
                .font(.system(size: 12.5))
                .monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
    }

    private var caseTable: some View {
        let deltas = Dictionary(uniqueKeysWithValues: (comparison?.cases ?? []).map { ($0.caseID, $0) })
        return VStack(alignment: .leading, spacing: 4) {
            EvalSectionTitle("Cases")
            EvalTableRow {
                EvalCell("Case", width: nil, alignment: .leading, muted: true)
                EvalCell("Pass", width: 64, muted: true)
                if comparison != nil { EvalCell("Δ pass", width: 64, muted: true) }
                EvalCell("Score", width: 56, muted: true)
                EvalCell("Recall", width: 56, muted: true)
                EvalCell("Precision", width: 64, muted: true)
                EvalCell("Cost", width: 64, muted: true)
            }
            ForEach(run.cases.map(EvalCaseRollup.init)) { rollup in
                EvalTableRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rollup.title).lineLimit(1)
                        Text(subtitle(rollup)).font(.system(size: 11)).foregroundStyle(failureColor(rollup)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    EvalCell(EvalFormat.percent(rollup.passRate), width: 64)
                    if comparison != nil { EvalCell(EvalFormat.signedPoints(deltas[rollup.caseID]?.change), width: 64, muted: true) }
                    EvalCell(EvalFormat.score(rollup.score), width: 56)
                    EvalCell(EvalFormat.percent(rollup.recall), width: 56)
                    EvalCell(EvalFormat.percent(rollup.precision), width: 64)
                    EvalCell(EvalFormat.dollars(rollup.costUSD), width: 64)
                }
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
    }

    private func subtitle(_ rollup: EvalCaseRollup) -> String {
        let kind = EvalFormat.title(rollup.kind)
        guard let failure = rollup.failures.first else { return kind }
        return "\(kind) · \(EvalFormat.title(failure))"
    }

    private func failureColor(_ rollup: EvalCaseRollup) -> Color {
        rollup.failures.isEmpty ? Tokens.text3 : Tokens.stuck
    }

    private func format(_ value: Double?, _ unit: EvalMetricDelta.Unit) -> String {
        switch unit {
        case .percent: EvalFormat.percent(value)
        case .score: EvalFormat.score(value)
        case .dollars: EvalFormat.dollars(value)
        }
    }

    private func color(_ improved: Bool?) -> Color {
        guard let improved else { return Tokens.text2 }
        return improved ? Tokens.done : Tokens.stuck
    }
}
#endif
