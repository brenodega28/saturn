import SaturnCore
import SaturnUI
import SwiftUI

struct PlanModePicker: View {
    let selection: PlanMode
    let onSelect: (PlanMode) -> Void

    var body: some View {
        ComposerMenu(title: selection.title, accessibilityTitle: "Mode: \(selection.title)", identifier: "plan-mode-picker-trigger") {
            ForEach(PlanMode.allCases, id: \.self) { option in
                Button { onSelect(option) } label: {
                    if option == selection { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
        }
        .help("Spec drafts a spec for you to approve. Vibe creates tasks that merge without your approval.")
    }
}

struct ComposerMenu<Items: View>: View {
    let title: String
    let accessibilityTitle: String
    let identifier: String
    @ViewBuilder let items: () -> Items
    @State private var isHovered = false

    var body: some View {
        Menu(content: items) {
            HStack(spacing: 5) {
                Text(title)
                    .foregroundStyle(Tokens.text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Tokens.text3)
                    .padding(.leading, 1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityIdentifier(identifier)
    }
}
