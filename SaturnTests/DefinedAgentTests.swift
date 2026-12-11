import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct DefinedAgentTests {
    @Test func listsBuiltInsInKindOrder() {
        let agents = DefinedAgent.list(ProjectConfig())
        #expect(agents.map(\.kind) == [.commander, .pilot, .builder, .checker])
        #expect(agents.allSatisfy { !$0.isProfile })
    }

    @Test func listsProfilesByNameAfterBuiltIns() {
        let config = ProjectConfig(agents: [
            AgentProfile(id: "zed", name: "Zed", kind: .checker),
            AgentProfile(id: "alpha", name: "alpha", kind: .builder),
        ])
        #expect(DefinedAgent.list(config).map(\.name) == ["Commander", "Pilot", "alpha", "Zed"])
    }

    @Test func mixedProfilesReplaceBuilderAndChecker() {
        let config = ProjectConfig(agents: [
            AgentProfile(id: "react-builder", name: "React Builder", kind: .builder),
            AgentProfile(id: "django-builder", name: "Django Builder", kind: .builder),
            AgentProfile(id: "code-reviewer", name: "Code Reviewer", kind: .checker),
        ])
        let agents = DefinedAgent.list(config)
        #expect(agents.map(\.name) == ["Commander", "Pilot", "Code Reviewer", "Django Builder", "React Builder"])
        #expect(agents.filter { !$0.isProfile }.map(\.kind) == [.commander, .pilot])
    }

    @Test func checkerProfilesKeepBuiltInBuilder() {
        let config = ProjectConfig(agents: [AgentProfile(id: "qa", name: "QA Engineer", kind: .checker)])
        #expect(DefinedAgent.list(config).map(\.name) == ["Commander", "Pilot", "Builder", "QA Engineer"])
    }

    @Test func noProfilesKeepAllBuiltIns() {
        #expect(DefinedAgent.list(ProjectConfig()).map(\.name) == ["Commander", "Pilot", "Builder", "Checker"])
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
        #expect(agents.map(\.model) == ["opus", "haiku", "opus"])
        #expect(agents.map(\.profileID) == [nil, "dj", "qa"])
    }

    @Test func antigravityRoleModelsAndTitlesResolveCleanly() {
        let config = ProjectConfig(
            agents: [AgentProfile(id: "qa", name: "QA", kind: .checker, model: "agy:gemini-pro-orchestrator-neon")],
            preferences: ProjectPreferences(roleModels: ["lead": "agy:gemini-4-neon-high", "builder": "agy:claude-opus-5-5-high"])
        )
        let agents = DefinedAgent.list(config)
        #expect(agents.map(\.model) == ["agy:gemini-4-neon-high", "agy:claude-opus-5-5-high", "agy:gemini-pro-orchestrator-neon"])
        #expect("agy:gemini-4-neon-high".modelTitle == "Gemini 4 Neon (High)")
        #expect("agy:claude-opus-5-5-high".modelTitle == "Claude Opus 5.5 (High)")
        #expect("agy:gemini-pro-orchestrator-neon".modelTitle == "Orchestrator (Neon)")
        #expect("opus".modelTitle == "Opus")
    }
}
