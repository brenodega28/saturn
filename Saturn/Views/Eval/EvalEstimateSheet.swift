#if DEBUG
import SaturnCore
import SaturnUI
import SwiftUI

struct EvalEstimateSheet: View {
    let estimate: EvalEstimate
    let caseCount: Int
    let repeats: Int
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Run the eval suite?").font(.system(size: 17, weight: .bold))
            Text("\(caseCount) \(caseCount == 1 ? "case" : "cases") × \(repeats) \(repeats == 1 ? "repeat" : "repeats") will run in scratch clones. Nothing starts until you confirm.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                EvalStatTile(title: "Estimated cost", value: EvalFormat.dollars(estimate.estimatedUSD), detail: "baseline × repeats + judge")
                EvalStatTile(title: "Estimated time", value: EvalFormat.minutes(estimate.estimatedMinutes))
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Confirm and Run", action: confirm)
                    .buttonStyle(PillButtonStyle(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Tokens.window)
    }
}
#endif
