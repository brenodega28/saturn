import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct DefinedAgentTests {
    @Test func listsBuiltInsInKindOrder() {
        let agents = DefinedAgent.list(ProjectConfig())
        #expect(agents.map(\.kind) == [.lead, .builder, .checker])
        #expect(agents.allSatisfy { !$0.isProfile })
    }

    @Test func listsProfilesByNameAfterBuiltIns() {
        let config = ProjectConfig(agents: [
            AgentProfile(id: "zed", name: "Zed", kind: .checker),
            AgentProfile(id: "alpha", name: "alpha", kind: .builder),
        ])
        #expect(DefinedAgent.list(config).map(\.name) == ["Lead", "Builder", "Checker", "alpha", "Zed"])
    }

    @Test func profileFallsBackToItsKind() {
        let config = ProjectConfig(agents: [AgentProfile(id: "qa", name: "QA", kind: .checker, skills: ["qa-engineer"])])
        let profile = DefinedAgent.list(config).last
        #expect(profile?.isProfile == true)
        #expect(profile?.model == AgentKind.checker.builtInRole.model)
        #expect(profile?.role == AgentKind.checker.builtInRole)
        #expect(profile?.skills == ["qa-engineer"])
    }

    @Test func roleOverridesReachRoleCardsAndProfileFallbacks() {
        let config = ProjectConfig(
            agents: [AgentProfile(id: "qa", name: "QA", kind: .checker), AgentProfile(id: "dj", name: "Dj", kind: .builder, model: "haiku")],
            preferences: ProjectPreferences(roleModels: ["checker": "opus", "builder": "fable"])
        )
        let agents = DefinedAgent.list(config)
        #expect(agents.map(\.model) == ["opus", "fable", "opus", "haiku", "opus"])
        #expect(agents.map(\.profileID) == [nil, nil, nil, "dj", "qa"])
    }
}
