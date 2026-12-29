import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerPageHost: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    @State private var snapshot: ExplorerSnapshotInfo?
    @State private var loadFailure: String?

    private var projectID: Int64 { project.id ?? 0 }
    private var run: LiveExplorerRun? { workspace.explorerRun(for: projectID) }

    var body: some View {
        ExplorerView(
            snapshot: snapshot,
            run: run ?? loadFailure.map(failedRun),
            actions: ExplorerActions(
                generate: generate,
                cancel: { Task { await workspace.cancelExplorer(projectID: projectID) } },
                openFile: { workspace.openExplorerFile($0, in: project) },
                askCommander: { workspace.askCommander(about: $0, in: project) }
            )
        )
        .task(id: run == nil) { await load() }
    }

    private func generate() {
        loadFailure = nil
        Task { await workspace.generateExplorer(projectID: projectID) }
    }

    private func load() async {
        do {
            snapshot = try await workspace.explorer(for: projectID)
            loadFailure = nil
        } catch {
            loadFailure = error.localizedDescription
        }
    }

    private func failedRun(_ message: String) -> LiveExplorerRun {
        LiveExplorerRun(phase: .mapping, done: 0, total: 0, startedAt: Date(), error: message)
    }
}
