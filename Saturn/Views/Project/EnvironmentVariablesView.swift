import SaturnCore
import SaturnUI
import SwiftUI

struct EnvironmentVariablesView: View {
    let projectName: String
    let model: EnvironmentVariablesModel
    let onClose: () -> Void

    @State private var revealed: Set<String> = []
    @State private var editing: String?
    @State private var editValue = ""
    @State private var newName = ""
    @State private var newValue = ""
    @State private var pendingDelete: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Environment Variables").font(.system(size: 20, weight: .bold))
                Text("Secrets for \(projectName), stored in the Keychain and injected into the crew’s commands.")
                    .foregroundStyle(Theme.secondaryText)
            }
            if model.rows.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.rows) { row in rowView(row) }
                    }
                }
                .frame(maxHeight: 360)
            }
            addForm
            if let error = model.error {
                Text(error).foregroundStyle(Theme.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Text("Agents on this Mac can’t be fully isolated from running processes, so treat these values as sensitive but not sandboxed.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done", action: onClose).buttonStyle(.primaryPill).keyboardShortcut(.cancelAction)
            }
        }
        .padding(26)
        .frame(width: 600)
        .task { await model.refresh() }
        .confirmationDialog(
            "Delete \(pendingDelete ?? "")?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let name = pendingDelete else { return }
                pendingDelete = nil
                Task { await model.remove(name: name) }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("The value is removed from the Keychain. This can’t be undone.")
        }
    }

    private var emptyState: some View {
        Text("No environment variables yet. Add one below, or wait for an agent to request it.")
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Theme.fillRaised, in: .rect(cornerRadius: 10, style: .continuous))
    }

    private func rowView(_ row: EnvVariableRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(row.name).font(.system(size: 13, weight: .semibold, design: .monospaced))
                Spacer(minLength: 8)
                if editing == row.name {
                    SecureField("Value", text: $editValue).textFieldStyle(.roundedBorder).frame(width: 200)
                    Button("Save") { commitEdit(row.name) }.buttonStyle(.primaryPill).disabled(editValue.isEmpty)
                    Button("Cancel") { editing = nil }.buttonStyle(.pill)
                } else {
                    Text(display(row))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(row.hasValue ? Theme.primaryText : Theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Button { toggleReveal(row.name) } label: {
                        Image(systemName: revealed.contains(row.name) ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.plain)
                    .disabled(!row.hasValue)
                    .help(revealed.contains(row.name) ? "Hide value" : "Reveal value")
                    .accessibilityLabel(revealed.contains(row.name) ? "Hide \(row.name)" : "Reveal \(row.name)")
                    Button(row.hasValue ? "Edit" : "Set") {
                        editValue = ""
                        editing = row.name
                    }
                    .buttonStyle(.pill)
                    Button { pendingDelete = row.name } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.danger)
                        .help("Delete")
                        .accessibilityLabel("Delete \(row.name)")
                }
            }
            if row.isRequestedEmpty {
                Text(row.requestedLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.caution)
            }
            if let reason = row.reason, !reason.isEmpty {
                Text(reason).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(row.isRequestedEmpty ? Tokens.cautionBackground : Theme.fillRaised, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay {
            if row.isRequestedEmpty {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Tokens.cautionLine)
            }
        }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("NAME", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .autocorrectionDisabled()
                SecureField("Value", text: $newValue).textFieldStyle(.roundedBorder)
                Button("Add", action: add).buttonStyle(.primaryPill).disabled(newName.isEmpty || newValue.isEmpty)
            }
            if !newName.isEmpty, let message = model.validationError(for: newName) {
                Text(message).font(.system(size: 12)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func display(_ row: EnvVariableRow) -> String {
        guard row.hasValue else { return "empty" }
        return revealed.contains(row.name) ? row.value : "••••••••"
    }

    private func toggleReveal(_ name: String) {
        if revealed.contains(name) { revealed.remove(name) } else { revealed.insert(name) }
    }

    private func commitEdit(_ name: String) {
        let value = editValue
        Task {
            if await model.save(name: name, value: value) { editing = nil }
        }
    }

    private func add() {
        let name = newName
        let value = newValue
        guard model.validationError(for: name) == nil else { return }
        Task {
            if await model.save(name: name, value: value) {
                newName = ""
                newValue = ""
            }
        }
    }
}

struct EnvironmentVariablesSheet: View {
    @Environment(DaemonWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let project: Project
    @State private var model: EnvironmentVariablesModel?

    var body: some View {
        Group {
            if let model {
                EnvironmentVariablesView(projectName: project.name, model: model) { dismiss() }
                    .onChange(of: workspace.envRevision) { Task { await model.refresh() } }
            }
        }
        .onAppear {
            guard model == nil, let id = project.id else { return }
            let workspace = workspace
            model = EnvironmentVariablesModel(
                projectId: id, store: KeychainProjectEnvironmentStore(),
                list: { try await workspace.send(EnvCommands.List(projectId: id)).variables },
                touch: { name in try await workspace.send(EnvCommands.Touch(projectId: id, name: name)) }
            )
        }
    }
}
