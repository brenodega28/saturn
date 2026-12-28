import AppKit
import SaturnCore

private struct ResetAllDataRequest: DaemonCommand {
    static let name = "reset_all_data"
    let confirm: String
}

enum ClearAllDataError: LocalizedError {
    case daemonDidNotExit

    var errorDescription: String? {
        "The Saturn daemon didn’t shut down after clearing its data. Quit and reopen Saturn."
    }
}

enum ClearAllDataCopy {
    static let title = "Clear all Saturn data?"
    static let confirmButton = "Clear All Data"
    static let deleted = "Deleted: your projects list, chats, tasks, runs, specs, transcripts, logs, settings and the saved API key."
    static let kept = "Kept: your repos and their .saturn/ folders, worktrees and crew branches, your Claude Code login and the daemons on your SSH hosts."
    static let tail = "Saturn restarts into the welcome screen. This can’t be undone."
    static let message = [deleted, kept, tail].joined(separator: "\n\n")
}

extension AppModel {
    func clearAllData() async throws {
        let paths = LocalDaemon.paths
        let connection = local.connection
        _ = try await connection.send(ResetAllDataRequest(confirm: "RESET"))
        stopAllConnections()
        guard await Self.waitUntilStopped(paths, timeout: .seconds(10)) else { throw ClearAllDataError.daemonDidNotExit }
        Self.removeDefaults()
        relaunch()
    }

    private static func waitUntilStopped(_ paths: AppPaths, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while LocalDaemon.isListening(paths) {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return true
    }

    private static func removeDefaults() {
        let environment = ProcessInfo.processInfo.environment
        let domain = AppDefaults.suiteName(for: environment) ?? Bundle.main.bundleIdentifier
        guard let domain else { return }
        UserDefaults().removePersistentDomain(forName: domain)
    }

    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
