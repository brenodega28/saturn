import Foundation
import Observation
import SaturnCore

struct AgentCLIClient {
    var list: () async throws -> [AgentCLI]
    var check: () async throws -> [AgentCLI]
    var update: (AgentCLI.Provider) async throws -> AgentCLI

    @MainActor
    static func live(_ connection: DaemonConnection) -> AgentCLIClient {
        AgentCLIClient(
            list: { try await connection.send(AgentCLICommands.List()).agents },
            check: { try await connection.send(AgentCLICommands.Check()).agents },
            update: { try await connection.send(AgentCLICommands.Update(provider: $0)).agent }
        )
    }
}

@MainActor
@Observable
final class AgentCLIsModel {
    private(set) var agents: [AgentCLI] = []
    private(set) var problem: String?
    @ObservationIgnored private let client: AgentCLIClient

    init(client: AgentCLIClient) {
        self.client = client
    }

    func apply(_ agents: [AgentCLI]) {
        self.agents = agents
    }

    func load() async {
        await run { apply(try await client.list()) }
    }

    func check() async {
        await run { apply(try await client.check()) }
    }

    func update(_ provider: AgentCLI.Provider) async {
        await run { replace(try await client.update(provider)) }
    }

    private func replace(_ agent: AgentCLI) {
        guard let index = agents.firstIndex(where: { $0.provider == agent.provider }) else {
            agents.append(agent)
            return
        }
        agents[index] = agent
    }

    private func run(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

extension AgentCLI {
    var canUpdate: Bool { updateAvailable && state != .updating }

    var versionText: String { installedVersion ?? "Not installed" }

    var statusText: String {
        switch state {
        case .updating: "Updating…"
        case .checking: "Checking…"
        case .failed: error ?? "Failed"
        case .idle:
            if updateAvailable, let installedVersion, let latestVersion {
                "Update available: \(installedVersion) → \(latestVersion)"
            } else if latestVersion == nil {
                "Latest version unknown"
            } else {
                "Up to date"
            }
        }
    }

    var modelProviderID: String {
        switch provider {
        case .claude: ModelCatalog.claudeProviderID
        case .antigravity: ModelCatalog.antigravityProviderID
        }
    }
}
