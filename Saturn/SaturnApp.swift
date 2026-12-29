import SaturnCore
import SaturnUI
import SwiftUI

@main
struct SaturnApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var launch = Launch.connecting(.checking)
    @State private var updater = Updater()

    var body: some Scene {
        Window("Saturn", id: WindowID.main) {
            Group {
                switch launch {
                case .ready(let model, let report):
                    RootView()
                        .environment(model)
                        .modifier(OrbitRepairNoteOverlay(report: report))
                        .onAppear { appDelegate.model = model }
                        .modifier(SettingsLinkRouting())
                        .onOpenURL { url in
                            if let link = ChatLink(url: url) { model.open(link) }
                        }
                case .failed(let message, let report):
                    LaunchFailureView(message: message, report: report) {
                        launch = .connecting(.checking)
                    }
                case .connecting(let phase):
                    ConnectingView(phase: phase)
                        .task { launch = await Launch.start { launch = .connecting($0) } }
                }
            }
            .followsAppearance()
            .tint(Theme.accent)
        }
        .defaultSize(width: 1280, height: 820)
        .handlesExternalEvents(matching: Set(ChatLink.schemes))
        .commands {
            if case .ready(let model, _) = launch {
                AppCommands(model: model, updater: updater)
            }
        }

        WindowGroup("Saturn", id: WindowID.detail, for: DetailDestination.self) { $destination in
            if case .ready(let model, _) = launch {
                DetailWindow(destination: destination)
                    .environment(model)
                    .modifier(ChatLinkRouting(model: model))
                    .followsAppearance()
                    .tint(Theme.accent)
                    .navigationTitle(destination?.title ?? "Saturn")
            }
        }
        .defaultSize(width: 900, height: 700)
        .handlesExternalEvents(matching: [])

        Settings {
            if case .ready(let model, _) = launch {
                AppSettingsView(updater: updater)
                    .environment(model)
                    .environment(model.local).actionTracker(model.local)
                    .followsAppearance()
                    .tint(Theme.accent)
            }
        }

        Window("Worktrees", id: WindowID.debugWorktrees) {
            if case .ready(let model, _) = launch {
                DebugWorktreesView()
                    .environment(model)
                    .environment(model.local).actionTracker(model.local)
                    .followsAppearance()
                    .tint(Theme.accent)
            }
        }
        .defaultSize(width: 760, height: 560)
        .handlesExternalEvents(matching: [])
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var model: AppModel?

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        model?.stopAllAppsImmediately()
        model?.stopAllConnections()
    }
}

private struct ChatLinkRouting: ViewModifier {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard let link = ChatLink(url: url) else { return .systemAction }
            openWindow(id: WindowID.main)
            model.open(link)
            return .handled
        })
    }
}

enum WindowID {
    static let main = "main"
    static let debugWorktrees = "debug-worktrees"
    static let detail = "detail"
}

enum Launch {
    case connecting(LaunchPhase)
    case ready(AppModel, OrbitReport)
    case failed(String, OrbitReport)

    @MainActor
    static func start(phase: (LaunchPhase) -> Void = { _ in }) async -> Launch {
        let clientPaths = AppPaths.standard
        LegacyMigration.runIfNeeded(paths: [LocalDaemon.paths, clientPaths])
        do {
            let local = try await LocalDaemon.connect(clientPaths: clientPaths, phase: phase)
            let model = AppModel(connection: local.connection, clientPaths: clientPaths, daemonPaths: LocalDaemon.paths)
            if local.outdatedBusyCount > 0 {
                model.alert = AppAlert(
                    title: "Orbit is out of date",
                    message: "It’s still running an older build because \(local.outdatedBusyCount) agent\(local.outdatedBusyCount == 1 ? " is" : "s are") working. Some chats may not load until it restarts. When they finish, choose Stop Orbit from the Saturn menu and open Saturn again."
                )
            }
            return .ready(model, local.report)
        } catch let failure as OrbitLaunchFailure {
            return .failed(failure.message, failure.report)
        } catch {
            return .failed(error.localizedDescription, .empty)
        }
    }
}

struct ConnectingView: View {
    var phase: LaunchPhase = .connecting

    var body: some View {
        LaunchSplash(status: phase.status)
            .frame(minWidth: 520, minHeight: 300)
    }
}

struct LaunchFailureView: View {
    let message: String
    var report: OrbitReport = .empty
    let retry: () async -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Saturn couldn’t reach Orbit").font(.title2.bold())
            Text(message).foregroundStyle(Theme.secondaryText).textSelection(.enabled).multilineTextAlignment(.center)
            if !report.checks.isEmpty {
                OrbitCheckList(checks: report.checks)
                    .frame(maxWidth: 520)
            }
            Text(LocalDaemon.paths.root.path).font(Theme.monospaced).foregroundStyle(Theme.tertiaryText)
            HStack(spacing: 8) {
                Button("Copy details", action: copyDetails).buttonStyle(.pill)
                Button("Try Again") { Task { await retry() } }.buttonStyle(.primaryPill)
            }
        }
        .padding(40)
        .frame(minWidth: 520, minHeight: 300)
    }

    var details: String {
        [message, LocalDaemon.paths.root.path, report.details].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private func copyDetails() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details, forType: .string)
    }
}

private struct SettingsLinkRouting: ViewModifier {
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.onOpenURL { url in
            guard let scheme = url.scheme?.lowercased(), ChatLink.schemes.contains(scheme), url.host() == "settings" else { return }
            let tab = url.pathComponents.dropFirst().first
            if let tab { AppDefaults.store.set(tab, forKey: AppSettingsView.tabKey) }
            openSettings()
        }
    }
}
