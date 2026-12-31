import SaturnCore
import SaturnUI
import SwiftUI

struct ChatRunCard: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let chat: Chat
    let project: Project
    @State private var askingFix: Set<String> = []

    var body: some View {
        let instances = workspace.displayInstances(in: project)
        if !instances.isEmpty {
            RunCard(instances: instances, host: nil, actions: actions, knownPorts: workspace.knownPorts(in: project), askingFix: askingFix)
                .frame(maxWidth: Tokens.Size.transcript)
                .frame(maxWidth: .infinity)
                .padding(EdgeInsets(top: 6, leading: 28, bottom: 8, trailing: 28))
                .transition(.opacity)
        }
    }

    private var actions: RunCardActions {
        RunCardActions(
            start: { instance in Task { await workspace.startInstance(instance, in: project) } },
            stop: { instance in Task { await workspace.stopInstance(named: instance.name, in: project) } },
            restart: { instance in Task { await workspace.restartInstance(named: instance.name, in: project) } },
            stopAll: { Task { await workspace.stopApps(in: project) } },
            logs: { instance in
                model.isAppOutputShown = true
                Task { await workspace.showAppOutput(ofInstance: instance.name, in: project) }
            },
            askPilotToFix: { instance in
                guard askingFix.insert(instance.name).inserted else { return }
                Task {
                    await workspace.askPilotToFix(instance, in: chat, of: project)
                    askingFix.remove(instance.name)
                }
            }
        )
    }
}
