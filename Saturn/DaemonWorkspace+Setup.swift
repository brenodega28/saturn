import SaturnCore
import Foundation

extension AppModel {
    var pendingSetup: (workspace: DaemonWorkspace, project: Project)? {
        guard case .project(let ref) = selection, let workspace = workspace(for: ref.daemon),
              let project = workspace.project(withID: ref.id), workspace.isPendingSetup(project) else { return nil }
        return (workspace, project)
    }
}

extension DaemonWorkspace {
    func needsSetup(_ project: Project) -> Bool {
        !project.isGlobal && !project.isRemote && !hasConfig(project)
    }

    func isPendingSetup(_ project: Project) -> Bool {
        guard let id = project.id, needsSetup(project) else { return false }
        return !setupAttempts.contains(id) || setupsInFlight.contains(id)
    }

    func applyRecommendedSetup(_ project: Project) async {
        guard let id = project.id, needsSetup(project), !setupAttempts.contains(id) else { return }
        setupAttempts.insert(id)
        setupsInFlight.insert(id)
        defer { setupsInFlight.remove(id) }

        do {
            let setup = try await ProjectSetup.run(for: project, git: git(for: project))
            updateSettings(setup.settings, for: project)
        } catch {
            alert = AppAlert(title: "Couldn’t set up \(project.name)", message: error.localizedDescription)
            return
        }
        reloadConfig(for: project)
        app.selection = .project(ref(id))
        showChat(in: project)
        await openOnboarding(project)
    }

    func retrySetup(_ session: LiveAgentSession) {
        dispatch(
            "Couldn’t retry the setup of \(AgentNaming.displayName(of: session.agent))",
            key: ActionKey.retrySetup(agentID: session.id),
            AgentCommands.Perform(agentID: session.id, action: .retrySetup)
        )
    }

    func openOnboardingIfNeeded(_ project: Project) async {
        guard let id = project.id, !project.isGlobal, !project.isRemote, hasConfig(project), !onboardingChecks.contains(id) else { return }
        onboardingChecks.insert(id)
        guard OnboardingDefinition.bundled.needsOnboarding(repository: project.filesRoot) else { return }
        await openOnboarding(project)
    }

    func openOnboarding(_ project: Project) async {
        guard let id = project.id, !project.isGlobal, !project.isRemote, !onboardingsInFlight.contains(id) else { return }
        onboardingsInFlight.insert(id)
        defer { onboardingsInFlight.remove(id) }
        guard let chat = await command("Couldn’t start onboarding with the Commander", ChatCommands.OpenOnboarding(projectID: id)) else { return }
        chatRevision += 1
        showRequest(chat)
    }
}
