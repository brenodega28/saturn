import SaturnCore
import SwiftUI

struct GrillLevelPicker: View {
    let selection: GrillLevel
    var isBusy = false
    let onSelect: (GrillLevel) -> Void

    var body: some View {
        ComposerMenu(title: "Grill: \(selection.title)", accessibilityTitle: "Grill: \(selection.title)", identifier: "grill-level-picker-trigger", isBusy: isBusy) {
            ForEach(GrillLevel.allCases, id: \.self) { option in
                Button { onSelect(option) } label: {
                    if option == selection { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
        }
        .help("How much the agent asks before it drafts or creates work")
    }
}
