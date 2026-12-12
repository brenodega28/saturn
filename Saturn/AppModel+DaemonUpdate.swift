import SaturnCore
import Foundation

extension AppModel {
    func isUpdatingDaemon(_ workspace: DaemonWorkspace) -> Bool {
        updatingDaemons.contains(workspace.id)
    }

    func updateDaemon(_ workspace: DaemonWorkspace) async {
        guard updatingDaemons.insert(workspace.id).inserted else { return }
        defer { updatingDaemons.remove(workspace.id) }
        daemonUpdateProblems[workspace.id] = nil
        do {
            if workspace.isRemote {
                try await updateServerDaemon(workspace)
            } else {
                try await restartLocalDaemon(workspace)
            }
            try await workspace.connection.client.waitUntilConnected(timeout: .seconds(120))
            await workspace.machine.refresh()
        } catch {
            daemonUpdateProblems[workspace.id] = error.localizedDescription
        }
    }

    private func updateServerDaemon(_ workspace: DaemonWorkspace) async throws {
        guard let destination = workspace.connection.destination else { return }
        await upgradeServer(workspace)
        if let problem = serverProblems[destination] {
            throw CommandFailure(code: .failed, message: problem.message)
        }
        workspace.connection.start()
    }

    private func restartLocalDaemon(_ workspace: DaemonWorkspace) async throws {
        defer { workspace.connection.start() }
        try await LocalDaemon.restart(workspace.connection, daemonPaths)
    }
}
