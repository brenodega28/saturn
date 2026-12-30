import Foundation

extension SaturnHost {
    func registerAgentCLICommands() {
        router.register(AgentCLICommands.List.self) { [unowned self] _ in
            AgentCLIList(agents: await agentCLIs.list(agentCLIInstalls))
        }
        router.register(AgentCLICommands.Check.self) { [unowned self] _ in
            AgentCLIList(agents: await agentCLIs.check(agentCLIInstalls))
        }
        router.register(AgentCLICommands.Update.self) { [unowned self] command in
            AgentCLIUpdateResult(agent: try await agentCLIs.update(command.provider, installs: agentCLIInstalls))
        }
    }

    func makeAgentCLIService(
        latest: any LatestVersionSource = AgentCLIReleaseFeed(), updateTimeout: Duration = AgentCLIService.defaultUpdateTimeout
    ) -> AgentCLIService {
        AgentCLIService(latest: latest, environment: runtime.processEnvironment, updateTimeout: updateTimeout, onChange: { [weak self] agents in
            await self?.broadcastAgentCLIs(agents)
        })
    }

    var agentCLIInstalls: [AgentCLIInstall] {
        AgentProvider.allCases.compactMap { provider in
            guard isSignedIn(provider), let executable = executable(for: provider) else { return nil }
            return AgentCLIInstall(provider: AgentCLI.Provider(provider), executable: executable)
        }
    }

    private func isSignedIn(_ provider: AgentProvider) -> Bool {
        switch provider {
        case .claude: runtime.providerMode != nil && runtime.isClaudeAccountReady
        case .antigravity: runtime.isAntigravityAccountReady
        }
    }

    private func executable(for provider: AgentProvider) -> URL? {
        switch provider {
        case .claude: runtime.claudeExecutable
        case .antigravity: runtime.agyExecutable
        }
    }

    private func broadcastAgentCLIs(_ agents: [AgentCLI]) {
        server?.broadcast(.event(.agentCLIs(agents: agents)))
    }
}
