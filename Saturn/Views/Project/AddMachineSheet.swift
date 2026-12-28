import SaturnCore
import SaturnUI
import SwiftUI

enum MachineKind: String, CaseIterable, Identifiable {
    case thisMac = "This Mac"
    case ssh = "SSH Host"

    var id: String { rawValue }
}

struct AddMachineSheetContent<Details: View>: View {
    let projectName: String
    @Binding var kind: MachineKind
    var isAdding = false
    var canAdd = true
    var error: String?
    let onAdd: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let details: () -> Details

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add Machine").font(.system(size: 20, weight: .bold))
                Text("Link a clone of \(projectName) on another machine. Saturn checks it has the same history, then lets you run the Commander and tasks there.")
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("Machine", selection: $kind) {
                ForEach(MachineKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            details()
            if let error {
                Text(error)
                    .foregroundStyle(Theme.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("add-machine-error")
            }
            HStack {
                if isAdding {
                    ProgressView().controlSize(.small)
                    Text("Linking…").foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.pill)
                    .keyboardShortcut(.cancelAction)
                Button("Add Machine", action: onAdd)
                    .buttonStyle(.primaryPill)
                    .disabled(!canAdd || isAdding)
            }
        }
        .padding(26)
        .frame(width: 600)
        .disabled(isAdding)
    }
}

struct ThisMacFolderSection: View {
    let path: String?
    let choose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill").foregroundStyle(Theme.link)
            Text(path ?? "No folder chosen")
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(path == nil ? Theme.tertiaryText : Theme.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Choose Folder…", action: choose).buttonStyle(.pill)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.fillRaised, in: .rect(cornerRadius: 10, style: .continuous))
    }
}

struct AddMachineSheet: View {
    private enum Field: Hashable {
        case host
        case path
    }

    @Environment(DaemonWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage("remoteFolder.lastHost", store: AppDefaults.store) private var lastHost = ""
    let project: Project

    @State private var kind = MachineKind.thisMac
    @State private var localPath: String?
    @State private var isChoosingFolder = false
    @State private var hostInput = ""
    @State private var connection: (destination: String, info: RemoteHostInfo)?
    @State private var browser: RemoteFolderBrowser?
    @State private var isConnecting = false
    @State private var isAdding = false
    @State private var error: String?
    @FocusState private var focus: Field?

    var body: some View {
        AddMachineSheetContent(
            projectName: project.name, kind: $kind, isAdding: isAdding || isConnecting, canAdd: canAdd, error: error,
            onAdd: add, onCancel: { dismiss() }
        ) {
            switch kind {
            case .thisMac: ThisMacFolderSection(path: localPath) { isChoosingFolder = true }
            case .ssh: sshSection
            }
        }
        .onAppear { hostInput = lastHost }
        .onChange(of: kind) { error = nil }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { localPath = url.path }
        }
    }

    private var canAdd: Bool {
        switch kind {
        case .thisMac: localPath != nil
        case .ssh: browser != nil
        }
    }

    private var sshSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Host", text: $hostInput, prompt: Text("Alias from ~/.ssh/config or user@host:port"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .focused($focus, equals: .host)
                    .onSubmit { Task { await connect() } }
                    .onChange(of: hostInput) {
                        connection = nil
                        browser = nil
                    }
                Button(connection == nil ? "Connect" : "Reconnect") { Task { await connect() } }
                    .buttonStyle(.pill)
                    .disabled(isConnecting || hostInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let connection, let browser {
                HostSummary(destination: connection.destination, info: connection.info)
                FolderNavigator(browser: browser, focus: $focus, pathField: .path, onOpen: add)
            }
        }
    }

    private func connect() async {
        let destination: String
        do {
            destination = try SSHDestination.normalize(hostInput)
        } catch {
            self.error = error.localizedDescription
            return
        }
        isConnecting = true
        error = nil
        defer { isConnecting = false }
        let host = workspace.remoteHost(destination)
        do {
            let info = try await host.probe()
            connection = (destination, info)
            browser = RemoteFolderBrowser(lister: host)
            lastHost = hostInput.trimmingCharacters(in: .whitespaces)
            focus = .path
        } catch {
            connection = nil
            browser = nil
            self.error = error.localizedDescription
        }
    }

    private func add() {
        let target: ProjectMachineCommands.MachineSpec
        let path: String
        switch kind {
        case .thisMac:
            guard let localPath else { return }
            target = workspace.isRemote ? ProjectMachineCommands.MachineSpec(daemonID: workspace.app.localID) : .thisMac
            path = localPath
        case .ssh:
            guard let connection, let browser else { return }
            target = ProjectMachineCommands.MachineSpec(destination: connection.destination)
            path = browser.resolvedPath
        }
        isAdding = true
        error = nil
        Task {
            defer { isAdding = false }
            do {
                try await workspace.addMachine(to: project, target: target, path: path)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
