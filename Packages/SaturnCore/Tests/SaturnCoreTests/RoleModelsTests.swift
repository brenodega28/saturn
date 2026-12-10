import Foundation
import Testing
import Yams
@testable import SaturnCore

@Suite struct ModelProviderCatalogTests {
    @Test func catalogRegistersClaudeAndAntigravityWithAllModels() throws {
        #expect(ModelCatalog.providers.map(\.id) == ["claude-code", "antigravity"])
        let claude = try #require(ModelCatalog.providers.first { $0.id == "claude-code" })
        #expect(claude.title == "Claude")
        #expect(claude.models.map(\.id) == ["opus", "sonnet", "haiku", "fable"])
        #expect(claude.models.allSatisfy { !$0.detail.isEmpty && $0.providerID == "claude-code" })
        #expect(claude.pinned.map(\.id) == ModelCatalog.fullNames)
        #expect(claude.pinned.allSatisfy { $0.detail == "Pinned" })

        let agy = try #require(ModelCatalog.providers.first { $0.id == "antigravity" })
        #expect(agy.title == "Antigravity")
        #expect(agy.models == AntigravityModels.defaultModels)
        #expect(agy.models.allSatisfy { $0.providerID == "antigravity" && $0.id.hasPrefix("agy:") })
    }

    @Test func optionLooksUpAliasesPinnedAndAntigravityIDs() {
        #expect(ModelCatalog.option(for: "opus")?.title == "Opus")
        #expect(ModelCatalog.option(for: "opus")?.detail == "Best plans and specs")
        #expect(ModelCatalog.option(for: "claude-sonnet-5-5")?.detail == "Pinned")
        #expect(ModelCatalog.option(for: "agy:gemini-4-neon-high")?.title == "Gemini 4 Neon (High)")
        #expect(ModelCatalog.option(for: "gemini-4-neon-high")?.id == "agy:gemini-4-neon-high")
        #expect(ModelCatalog.option(for: "agy:claude-opus-5-5-high")?.providerID == "antigravity")
        #expect(ModelCatalog.option(for: "claude-opus-4-1") == nil)
        #expect(ModelCatalog.option(for: "gpt-5") == nil)
    }

    @Test func providerResolvesClaudeAndAntigravityIncludingUnknownIDs() {
        #expect(ModelCatalog.provider(for: "haiku")?.id == "claude-code")
        #expect(ModelCatalog.provider(for: "claude-opus-4-1")?.id == "claude-code")
        #expect(ModelCatalog.provider(for: "agy:gemini-5-future-high")?.id == "antigravity")
        #expect(ModelCatalog.provider(for: "gemini-4-neon-high")?.id == "antigravity")
        #expect(ModelCatalog.provider(for: "agy:claude-opus-5-5-high")?.id == "antigravity")
        #expect(ModelCatalog.provider(for: "claude-") == nil)
        #expect(ModelCatalog.provider(for: "agy:") == nil)
        #expect(ModelCatalog.provider(for: "gpt-5") == nil)
    }
}

@Suite struct RoleModelsTests {
    @Test func roleModelsParseAndDropBlankValues() {
        let preferences = ProjectPreferences.parse("""
            branch_prefix: crew
            role_models:
              builder: opus
              checker: "  "
            """)
        #expect(preferences.roleModels == ["builder": "opus"])
    }

    @Test func roleModelsRoundTripAndAreOmittedWhenEmpty() throws {
        let preferences = ProjectPreferences(roleModels: ["builder": "opus", "lead": "claude-opus-4-1"])
        let yaml = try ProjectConfigLoader.encodeYAML(preferences)
        #expect(yaml.contains("role_models:"))
        #expect(ProjectPreferences.parse(yaml) == preferences)
        #expect(try !ProjectConfigLoader.encodeYAML(ProjectPreferences()).contains("role_models"))
    }

    @Test func settingModelChangesOnlyThatRole() {
        let preferences = ProjectPreferences(baseBranch: "main", roleModels: ["lead": "sonnet"])
        let updated = preferences.settingModel("opus", for: .builder)
        #expect(updated.roleModels == ["lead": "sonnet", "builder": "opus"])
        #expect(updated.baseBranch == "main")
        #expect(updated.settingModel(" ", for: .pilot).roleModels == ["builder": "opus", "commander": "sonnet"])
    }

    @Test func roleModelEditKeepsOtherPreferences() throws {
        let text = "base_branch: develop\nbranch_prefix: team\napprove_plans: false\n"
        let updated = ProjectPreferences.parse(try ModelChoiceEdit.settingRoleModel("opus", for: .builder, inPreferences: text))
        #expect(updated == ProjectPreferences(baseBranch: "develop", branchPrefix: "team", approvePlans: false, roleModels: ["builder": "opus"]))
        #expect(ProjectPreferences.parse(try ModelChoiceEdit.settingRoleModel("haiku", for: .pilot, inPreferences: nil)).roleModels == ["pilot": "haiku"])
        #expect(throws: (any Error).self) { try ModelChoiceEdit.settingRoleModel("opus", for: .builder, inPreferences: "approve_plans: [") }
    }

    @Test func profileModelEditKeepsOtherFields() throws {
        let text = "name: Django Builder\nkind: builder\nmodel: sonnet\ndescription: Builds Django\ninstructions: Use pytest\nskills:\n- django\n"
        let updated = try ModelChoiceEdit.settingProfileModel("opus", inProfile: text)
        let profile = try YAMLDecoder().decode(AgentProfile.self, from: updated)
        #expect(profile == AgentProfile(id: "", name: "Django Builder", kind: .builder, model: "opus", description: "Builds Django", instructions: "Use pytest", skills: ["django"]))
    }

    @Test func configRolesApplyValidOverrides() throws {
        let config = ProjectConfig(preferences: ProjectPreferences(roleModels: ["builder": "opus", "lead": "claude-opus-4-1", "checker": "gpt-5"]))
        #expect(config.roles.map(\.model) == ["claude-opus-4-1", "claude-opus-4-1", "opus", AgentKind.checker.defaultModel])
        #expect(config.pilot.model == "claude-opus-4-1")
        #expect(config.role("builder")?.model == "opus")
        #expect(config.role("checker")?.model == "sonnet")
        #expect(config.role("builder")?.prompt == AgentKind.builder.builtInRole.prompt)
    }

    @Test func noOverrideKeepsBuiltInModels() {
        let config = ProjectConfig()
        #expect(config.roles == AgentKind.projectKinds.map(\.builtInRole))
        #expect(config.pilot == AgentKind.pilot.builtInRole)
    }

    @Test func roleContextCarriesTheOverriddenRole() throws {
        let config = ProjectConfig(preferences: ProjectPreferences(roleModels: ["checker": "haiku"]))
        let context = RoleContext.build(kind: .checker, config: config, repository: FileManager.default.temporaryDirectory)
        #expect(context.role.model == "haiku")
    }
}

@MainActor
@Suite(.serialized) struct RoleModelSpawnTests {
    @Test func builderSpawnedAfterOverrideLaunchesWithThatModel() async throws {
        let h = try await AgentHarness.make()
        defer { h.cleanUp() }
        try ProjectConfigLoader.write(ProjectPreferences(roleModels: ["builder": "opus"]), repository: h.project.filesRoot)

        let session = try #require(try await h.runtime.spawn(in: h.project, kind: .builder, count: 1, git: h.repo.git, task: "Add a world line to the README").first)
        #expect(session.agent.model == "opus")
        try await waitUntil { session.agent.status == .idle && !h.launches().isEmpty }
        #expect(try #require(h.launches().first).contains("--model opus"))
    }

    @Test func explicitModelStillWinsOverTheOverride() async throws {
        let h = try await AgentHarness.make()
        defer { h.cleanUp() }
        try ProjectConfigLoader.write(ProjectPreferences(roleModels: ["builder": "opus"]), repository: h.project.filesRoot)

        let session = try #require(try await h.runtime.spawn(in: h.project, kind: .builder, count: 1, git: h.repo.git, model: "haiku").first)
        #expect(session.agent.model == "haiku")
    }

    @Test func pilotAgentUsesThePilotOverride() async throws {
        let h = try await AgentHarness.make()
        defer { h.cleanUp() }
        try ProjectConfigLoader.write(ProjectPreferences(roleModels: ["lead": "haiku"]), repository: h.project.filesRoot)
        let projectId = try #require(h.project.id)
        let chat = try h.database.insert(Chat(projectId: projectId, title: "Hi", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))

        let owner = try h.runtime.createChatOwner(in: h.project, taskId: try #require(chat.id))
        #expect(owner.agent.model == "haiku")
    }
}
