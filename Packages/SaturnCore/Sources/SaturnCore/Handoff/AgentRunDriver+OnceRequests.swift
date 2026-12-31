import Foundation

typealias OnceAction = @MainActor (AgentRunDriver) async throws -> String

extension AgentRunDriver {
    func askOnce(_ capability: PermissionCapability, text: String, agent: Agent, then action: @escaping OnceAction) throws -> String {
        let request = try runtime.requestOnce(capability, text: text, agent: agent)
        if let id = request.id { pendingOnceActions[id] = action }
        return "Saturn asked the user: \(text) Nothing happens until they answer. End your turn now; Saturn messages you with the result or the denial."
    }

    func onceAnswered(_ request: PermissionRequest, decision: PermissionDecision) {
        guard let id = request.id, let denialOutcome = request.capability.denialOutcome else { return }
        let action = pendingOnceActions.removeValue(forKey: id)
        guard decision == .allow else {
            tellAgent(request.agentId, "The user said no to: \(request.request) \(denialOutcome) Don’t retry it unless the user asks.")
            return
        }
        guard let action else {
            tellAgent(request.agentId, "The user allowed “\(request.request)”, but Saturn restarted since you asked and no longer has the request. Nothing changed; call the tool again if it’s still needed.")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let reply: String
            do {
                reply = try await action(self)
            } catch {
                reply = "The user allowed it, but it failed: \(error.localizedDescription) Nothing else changed."
            }
            self.tellAgent(request.agentId, reply)
        }
    }

    func tellAgent(_ agentId: Int64, _ text: String) {
        guard let agent = try? runtime.database.agent(id: agentId) else { return }
        runtime.session(for: agent)?.send(runtime.projectRedactor(projectId: agent.projectId).redact(text))
    }
}

private extension PermissionCapability {
    var denialOutcome: String? {
        switch self {
        case .manageProjects: "Nothing changed."
        case .runApps: "Nothing was started or stopped."
        default: nil
        }
    }
}
