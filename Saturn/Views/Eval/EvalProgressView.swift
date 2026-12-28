#if DEBUG
import SaturnCore
import SaturnUI
import SwiftUI

struct EvalProgressView: View {
    let run: EvalSuiteRun?
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EvalSectionTitle("Running") {
                if let run {
                    Text(EvalFormat.dollars(run.totals.costUSD)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(Tokens.text2)
                }
                Button("Cancel", action: cancel)
                    .buttonStyle(PillButtonStyle(height: 26))
                    .font(.system(size: 12))
            }
            if let run {
                ForEach(run.cases.map(EvalCaseRollup.init)) { rollup in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(rollup.title).lineLimit(1)
                            Text("\(EvalFormat.title(rollup.kind)) · \(rollup.caseID)").font(.system(size: 11)).foregroundStyle(Tokens.text3).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 6) {
                            ForEach(rollup.attempts, id: \.attempt) { attempt in
                                EvalStatusChip(status: attempt.status, label: "#\(attempt.attempt) \(EvalFormat.title(attempt.status))")
                            }
                        }
                        EvalCell(EvalFormat.dollars(rollup.costUSD), width: 64)
                    }
                    .font(.system(size: 12.5))
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Starting…").font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
                }
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
    }
}
#endif
