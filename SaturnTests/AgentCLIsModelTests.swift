import Foundation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct AgentCLIsModelTests {
    final class Calls {
        var updated: [AgentCLI.Provider] = []
        var checks = 0
    }

    func model(
        listed: [AgentCLI] = [], updated: AgentCLI? = nil, failing: Bool = false, calls: Calls = Calls()
    ) -> AgentCLIsModel {
        struct Boom: LocalizedError { var errorDescription: String? { "agentCLIs.update failed" } }
        return AgentCLIsModel(client: AgentCLIClient(
            list: { if failing { throw Boom() }; return listed },
            check: { calls.checks += 1; return listed },
            update: { provider in
                calls.updated.append(provider)
                if failing { throw Boom() }
                return updated ?? AgentCLI(provider: provider)
            }
        ))
    }

    let outdated = AgentCLI(provider: .claude, installedVersion: "2.1.2", latestVersion: "2.1.4", updateAvailable: true)

    @Test func applyReplacesRows() {
        let model = model()
        model.apply([outdated, AgentCLI(provider: .antigravity)])
        model.apply([AgentCLI(provider: .antigravity, installedVersion: "1.0.3")])
        #expect(model.agents.map(\.provider) == [.antigravity])
    }

    @Test func loadShowsListedAgents() async {
        let model = model(listed: [outdated])
        await model.load()
        #expect(model.agents == [outdated])
        #expect(model.problem == nil)
    }

    @Test func checkSendsCheck() async {
        let calls = Calls()
        let model = model(listed: [outdated], calls: calls)
        await model.check()
        #expect(calls.checks == 1)
        #expect(model.agents == [outdated])
    }

    @Test func updateSendsProviderAndRowFollowsResult() async {
        let calls = Calls()
        let done = AgentCLI(provider: .claude, installedVersion: "2.1.4", latestVersion: "2.1.4")
        let model = model(listed: [outdated], updated: done, calls: calls)
        await model.load()
        await model.update(.claude)
        #expect(calls.updated == [.claude])
        #expect(model.agents == [done])
    }

    @Test func failedCommandSetsProblem() async {
        let model = model(failing: true)
        await model.load()
        #expect(model.problem == "agentCLIs.update failed")
    }

    @Test func updateIsEnabledOnlyWhenAvailableAndNotUpdating() {
        #expect(outdated.canUpdate)
        var updating = outdated
        updating.state = .updating
        #expect(!updating.canUpdate)
        #expect(!AgentCLI(provider: .claude, installedVersion: "2.1.4", latestVersion: "2.1.4").canUpdate)
    }

    @Test func statusTextForEachState() {
        #expect(AgentCLI(provider: .claude, installedVersion: "2.1.4", latestVersion: "2.1.4").statusText == "Up to date")
        #expect(outdated.statusText == "Update available: 2.1.2 → 2.1.4")
        #expect(AgentCLI(provider: .claude, state: .updating).statusText == "Updating…")
        #expect(AgentCLI(provider: .claude, state: .checking).statusText == "Checking…")
        #expect(AgentCLI(provider: .claude, state: .failed, error: "boom").statusText == "boom")
    }

    @Test func unknownLatestVersionIsNotUpToDate() {
        let agy = AgentCLI(provider: .antigravity, installedVersion: "1.0.3")
        #expect(agy.statusText == "Latest version unknown")
        #expect(!agy.canUpdate)
        #expect(agy.versionText == "1.0.3")
    }

    @Test func updateReturningFailedAgentIsAppliedToItsRow() async {
        let failed = AgentCLI(provider: .claude, installedVersion: "2.1.2", latestVersion: "2.1.4", updateAvailable: true, state: .failed, error: "npm failed")
        let model = model(listed: [outdated, AgentCLI(provider: .antigravity)], updated: failed)
        await model.load()
        await model.update(.claude)
        #expect(model.agents[0] == failed)
        #expect(model.agents[0].statusText == "npm failed")
        #expect(model.agents.count == 2)
        #expect(model.problem == nil)
    }

    @Test func updateThrowingKeepsRowsAndShowsProblem() async {
        let calls = Calls()
        let working = model(listed: [outdated], calls: calls)
        await working.load()
        let failing = AgentCLIsModel(client: AgentCLIClient(
            list: { [] }, check: { [] },
            update: { _ in throw NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "already updating"]) }
        ))
        failing.apply([outdated])
        await failing.update(.claude)
        #expect(failing.agents == [outdated])
        #expect(failing.problem == "already updating")
    }

    @Test func providersMapToCatalogIDs() {
        #expect(AgentCLI(provider: .claude).modelProviderID == ModelCatalog.claudeProviderID)
        #expect(AgentCLI(provider: .antigravity).modelProviderID == ModelCatalog.antigravityProviderID)
    }

    @Test func versionTextFallsBackToNotInstalled() {
        #expect(AgentCLI(provider: .antigravity).versionText == "Not installed")
        #expect(outdated.versionText == "2.1.2")
    }
}
