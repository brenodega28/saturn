import SaturnCore
import Foundation

extension DaemonWorkspace {
    func explorer(for projectID: Int64) async throws -> ExplorerSnapshotInfo {
        try await send(ExplorerCommands.Get(projectID: projectID))
    }

    func generateExplorer(projectID: Int64) async {
        _ = await command("Couldn't generate the Explorer", ExplorerCommands.Generate(projectID: projectID))
    }

    func cancelExplorer(projectID: Int64) async {
        _ = await command("Couldn't cancel the Explorer run", ExplorerCommands.Cancel(projectID: projectID))
    }

    func explorerRun(for projectID: Int64) -> LiveExplorerRun? {
        live.explorers[String(projectID)].map(LiveExplorerRun.init)
    }

    func openExplorer(in project: Project) {
        guard let id = project.id else { return }
        showPage(.explorer(ref(id)))
    }

    func openExplorerFile(_ item: ExplorerItemInfo, in project: Project) {
        guard let path = item.path else { return }
        openFile(path, in: project, line: item.line)
    }

    func askCommander(about item: ExplorerItemInfo, in project: Project) {
        guard let id = project.id else { return }
        let message = PendingMessage(text: ExplorerAskCommander.prefill(for: item))
        Task {
            var commander = mainChat(in: project)
            if commander == nil {
                commander = await command("Couldn’t open the Commander chat", ChatCommands.MainChat(projectID: id))
                chatRevision += 1
            }
            guard let commander, let chatID = commander.id else { return }
            setDraftMessage(message, for: .chat(chatID))
            openChat(commander)
            composerFocusToken += 1
        }
    }
}

extension LiveExplorerRun {
    init(_ run: SaturnCore.LiveExplorerRun) {
        self.init(
            phase: ExplorerPhase(rawValue: run.phase.rawValue) ?? .mapping, done: run.done, total: run.total,
            startedAt: run.startedAt, error: run.error,
            recent: run.recent.map { ExplorerActivity(at: $0.at, tool: $0.tool, detail: $0.detail) }
        )
    }
}
