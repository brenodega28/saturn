import AppKit
import SaturnCore
import SaturnUI
import SwiftUI

extension DaemonWorkspace {
    func run(withID id: Int64) -> Run? {
        (try? database.run(id: id)) ?? nil
    }

    func runs(in projects: [Project]) -> [Run] {
        projects.compactMap(\.id).flatMap { (try? database.runs(projectId: $0)) ?? [] }
    }

    func runToStop() -> Run? {
        guard let ref = app.currentRef, ref.daemon == id else { return nil }
        let project = ref.id
        return connection.activeRuns(projectID: project).max { $0.startedAt < $1.startedAt }
    }

    func openPins(in project: Project) -> [(run: Run, pin: Pin)] {
        runs(in: [project]).filter { ProjectSignals.activeStatuses.contains($0.status) }.reversed().flatMap { run in
            ((try? database.pins(runId: run.id ?? -1)) ?? []).filter { $0.status == .open }.map { (run, $0) }
        }
    }

    func focusedPin() -> Pin? {
        guard let project = app.currentProject, app.currentWorkspace === self, let id = project.id else { return nil }
        let open = openPins(in: project)
        if let focused = focusedPinIDs[id], let match = open.first(where: { $0.pin.id == focused }) { return match.pin }
        return open.first?.pin
    }

    func stepPin(by offset: Int, opening: Bool = true) {
        guard let project = app.currentProject, app.currentWorkspace === self, let id = project.id else { return }
        let pins = openPins(in: project)
        guard !pins.isEmpty else { return }
        let current = focusedPinIDs[id].flatMap { focused in pins.firstIndex { $0.pin.id == focused } }
        let next = pins[current.map { ($0 + offset + pins.count) % pins.count } ?? 0]
        focusedPinIDs[id] = next.pin.id
        codeBrowser(for: project).open(next.pin.file, line: next.pin.startLine)
        if opening { app.open(.code) }
    }

    func heldForFailure(_ run: Run) -> Bool {
        guard let id = run.id, let hold = connection.holds[id] else { return false }
        return hold.reason == .stepFailed || hold.reason == .timedOut
    }
}

struct ContextCommands: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    @Environment(\.openWindow) private var openWindow
    let groups: [[String]]
    let target: CommandTarget

    static let agent = [["agent.open"], ["agent.pause", "agent.resume", "agent.stop", "agent.take-over", "agent.restart"], ["agent.pin"], ["agent.copy-worktree"]]
    static let run = [["run.open", "run.checks", "run.retry-step", "run.dry-run"], ["run.pause", "run.stop-target"], ["run.copy-id"]]
    static let pin = [["review.approve-pin", "review.request-change", "review.ask-agent", "review.dismiss"], ["review.encode"], ["navigate.next-pin", "review.copy-link"]]
    static let file = [["file.open-editor"], ["file.protect"], ["file.reveal", "file.copy-path"]]

    var body: some View {
        let context = CommandContext(model: model, workspace: workspace, openWindow: openWindow).with(target)
        let groups = groups.map { $0.compactMap(CommandRegistry.shared.command) }.filter { !$0.isEmpty }
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            ForEach(group) { command in
                if let isChecked = command.isChecked {
                    Toggle(command.title, isOn: Binding(get: { isChecked(context) }, set: { _ in command.perform(context) }))
                        .disabled(!command.isEnabled(context))
                } else {
                    Button(command.title) { command.perform(context) }
                        .keyboardShortcut(KeyBindings.shared.shortcut(for: command))
                        .disabled(!command.isEnabled(context))
                }
            }
        }
    }
}

struct PinPromptSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let prompt: PinPrompt
    @State private var text = ""
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.kind == .requestChange ? "Request a change" : "Ask the agent").font(.system(size: 15, weight: .semibold))
            Text("\(prompt.pin.title) · \((prompt.pin.file as NSString).lastPathComponent):\(prompt.pin.startLine)")
                .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .frame(minHeight: 90)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.black.opacity(0.25), in: .rect(cornerRadius: 8))
            if let result {
                Text(result).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(prompt.kind == .requestChange ? "Request Change" : "Send") {
                    switch prompt.kind {
                    case .requestChange:
                        workspace.setPin(prompt.pin, status: .changeRequested, response: text.isEmpty ? nil : text)
                        dismiss()
                    case .askAgent:
                        if workspace.askAgent(about: prompt.pin, question: text) { dismiss() } else { result = "Couldn’t reach the agent." }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(prompt.kind == .askAgent && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 460)
    }
}
