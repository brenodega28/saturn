import SaturnCore
import SaturnUI
import SwiftUI

struct PermissionModePicker: View {
    let agentName: String
    let mode: PermissionMode
    let onSelect: (PermissionMode) -> Void
    @State private var selection: PermissionMode

    init(agentName: String, mode: PermissionMode, onSelect: @escaping (PermissionMode) -> Void) {
        self.agentName = agentName
        self.mode = mode
        self.onSelect = onSelect
        _selection = State(initialValue: mode)
    }

    var body: some View {
        let binding = Binding(get: { selection }, set: { choose($0) })
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                SectionSegments(label: "Permission mode for \(agentName)", options: PermissionMode.allCases, title: \.title, selection: binding)
                    .fixedSize()
                Picker("Permission mode for \(agentName)", selection: binding) {
                    ForEach(PermissionMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            .help("What \(agentName) agents may do without asking. Applies to agents started from now on.")
            Text(selection.detail)
                .font(.system(size: 12))
                .foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: mode) { _, saved in selection = saved }
    }

    private func choose(_ mode: PermissionMode) {
        guard mode != selection else { return }
        selection = mode
        onSelect(mode)
    }
}
