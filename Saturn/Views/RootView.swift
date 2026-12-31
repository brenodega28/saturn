import AppKit
import SaturnUI
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    static let space = "root"

    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        content
            .frame(minWidth: 960, minHeight: 620)
            .environment(\.openURL, model.chatLinkOpenURLAction)
            .task { await model.launch() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.reloadAllConfigs()
            }
            .fileImporter(isPresented: $model.isOpenPanelPresented, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    Task { await model.openFolder(url) }
                }
            }
            .sheet(isPresented: $model.isClonePresented) {
                CloneRepositorySheet()
            }
            .sheet(isPresented: $model.isRemoteFolderPresented) {
                RemoteFolderSheet()
            }
            .sheet(item: $model.addMachineProject) { ref in
                if let workspace = model.workspace(for: ref.daemon), let project = workspace.project(withID: ref.id) {
                    AddMachineSheet(project: project).environment(workspace).actionTracker(workspace)
                }
            }
            .sheet(item: $model.environmentProject) { ref in
                if let workspace = model.workspace(for: ref.daemon), let project = workspace.project(withID: ref.id) {
                    EnvironmentVariablesSheet(project: project).environment(workspace).actionTracker(workspace)
                }
            }
            .overlay {
                if model.isPalettePresented {
                    CommandPalette(entrance: model.paletteEntrance)
                }
            }
            .coordinateSpace(.named(RootView.space))
            .alert(item: $model.alert) { alert in
                Alert(title: Text(alert.title), message: Text(alert.message))
            }
            .environment(model.local).actionTracker(model.local)
    }

    @ViewBuilder
    private var content: some View {
        if let sync = model.launchSync {
            LaunchSplash(status: sync.status)
        } else if let environment = model.environment {
            if !environment.isReady {
                FirstRunView(report: environment)
            } else if !model.hasOpenProjects {
                WelcomeView()
            } else if let setup = model.pendingSetup {
                LaunchSplash(status: "Setting up \(setup.project.name)…")
                    .task(id: setup.workspace.ref(of: setup.project)) { await setup.workspace.applyRecommendedSetup(setup.project) }
            } else {
                MainWindowView()
            }
        } else {
            LaunchSplash(status: "Checking your setup…")
        }
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            Theme.canvas
            RadialGradient(colors: [Color.adaptive(dark: 0x1D2A4A, light: 0xCFE0FF), .clear], center: UnitPoint(x: 0.12, y: 0.08), startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color.adaptive(dark: 0x3A1F3F, light: 0xF3D9F1), .clear], center: UnitPoint(x: 0.92, y: 0.9), startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}
