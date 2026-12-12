import SaturnCore
import SaturnUI
import SwiftUI

struct DaemonUpdateState {
    var isUpdating = false
    var isConfirming = false
    var runningTasks = 0
    var problem: String?
}

struct UpdateDaemonButton: View {
    let state: DaemonUpdateState
    let machine: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if state.isUpdating {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 12, weight: .semibold))
                }
                Text(state.isUpdating ? "Updating daemon…" : "Update daemon")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Tokens.text)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .overlay { Capsule().strokeBorder(Tokens.hair2) }
            .opacity(state.isUpdating ? 0.6 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state.isUpdating)
        .help("Install this Mac’s Saturn daemon on \(machine) and restart it")
        .accessibilityLabel(state.isUpdating ? "Updating the daemon on \(machine)" : "Update the daemon on \(machine)")
    }
}

struct DaemonUpdateProblem: View {
    let message: String

    var body: some View {
        Label {
            Text("Couldn’t update the daemon. \(message)").fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Tokens.stuck)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.stuckBackground, in: .rect(cornerRadius: 10, style: .continuous))
        .padding(EdgeInsets(top: 14, leading: 40, bottom: 0, trailing: 40))
        .accessibilityElement(children: .combine)
    }
}

struct DaemonUpdateConfirmation: View {
    let machine: String
    let runningTasks: Int
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Tokens.scrim.ignoresSafeArea().onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: 10) {
                Text(DaemonUpdate.confirmationTitle(machine: machine))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tokens.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(DaemonUpdate.confirmationMessage(runningTasks: runningTasks))
                    .font(.system(size: 13))
                    .foregroundStyle(Tokens.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel", action: cancel).buttonStyle(SecondaryPillStyle()).keyboardShortcut(.cancelAction)
                    Button("Update", action: confirm).buttonStyle(PrimaryPillStyle()).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 8)
            }
            .padding(22)
            .frame(width: 380)
            .background(Tokens.raised, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Tokens.hair2) }
            .shadow(color: Tokens.shadow, radius: 24, y: 8)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}

struct FactTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Tokens.caution)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Tokens.cautionBackground, in: Capsule())
    }
}
