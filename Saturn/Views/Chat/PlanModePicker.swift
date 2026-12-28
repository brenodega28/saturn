import SaturnCore
import SaturnUI
import SwiftUI

struct PlanModePicker: View {
    let selection: PlanMode
    var isBusy = false
    let onSelect: (PlanMode) -> Void

    var body: some View {
        ComposerMenu(title: selection.pickerLabel, accessibilityTitle: "Development: \(selection.title)", identifier: "plan-mode-picker-trigger", isBusy: isBusy) {
            ForEach(PlanMode.allCases, id: \.self) { option in
                Button { onSelect(option) } label: {
                    if option == selection { Label(option.pickerLabel, systemImage: "checkmark") } else { Text(option.pickerLabel) }
                }
            }
        }
        .help("Spec drafts a spec for you to approve. Vibe creates tasks that merge without your approval. Auto decides per piece of work: a spec for medium or large changes, Vibe for small ones.")
    }
}

struct MachinePicker: View {
    let machines: [ProjectMachine]
    let selection: ProjectMachine
    let onSelect: (ProjectMachine) -> Void

    var body: some View {
        ComposerMenu(title: selection.name, accessibilityTitle: "Machine: \(selection.name)", identifier: "machine-picker-trigger") {
            ForEach(machines) { option in
                Button { onSelect(option) } label: {
                    if option.daemonID == selection.daemonID { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                }
                .disabled(!option.isReachable)
            }
        }
        .help("Which machine runs this chat’s Commander and creates its tasks")
    }
}

struct ComposerMenu<Items: View>: View {
    let title: String
    let accessibilityTitle: String
    let identifier: String
    var isBusy = false
    @ViewBuilder let items: () -> Items
    @State private var isHovered = false

    var body: some View {
        Menu(content: items) {
            HStack(spacing: 5) {
                Text(title)
                    .foregroundStyle(Tokens.text)
                    .lineLimit(1)
                PickerIndicator(isBusy: isBusy)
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

struct PickerIndicator: View {
    let isBusy: Bool

    var body: some View {
        ZStack {
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(Tokens.text3)
                .opacity(isBusy ? 0 : 1)
            if isBusy {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                    .frame(width: 10, height: 10)
                    .accessibilityLabel("Saving")
            }
        }
        .padding(.leading, 1)
    }
}
