import Foundation
import Testing
import Yams
@testable import SaturnCore

@Suite struct AgentTierTests {
    @Test func tiersHaveTheirOwnIDsAndNames() {
        #expect(AgentKind.allCases.map(\.rawValue) == ["general", "commander", "pilot", "builder", "checker"])
        #expect([AgentKind.general, .commander, .pilot].map(\.name) == ["General", "Commander", "Pilot"])
        #expect(AgentKind.chatOwners.allSatisfy { $0.ownsChat })
        #expect(!AgentKind.builder.ownsChat && !AgentKind.checker.ownsChat)
    }

    @Test func oldIDsReadAsAliases() {
        #expect(AgentKind(id: "lead") == .pilot)
        #expect(AgentKind(id: "global-lead") == .general)
        #expect(AgentKind(id: "global_lead") == .general)
        #expect(AgentKind(id: "commander") == .commander)
        #expect(AgentKind(id: "nobody") == nil)
        #expect(AgentKind(rawValue: "lead") == nil)
    }

    @Test func leadDecodesByChatKind() {
        #expect(AgentKind(id: "lead", isTask: false) == .commander)
        #expect(AgentKind(id: "lead", isTask: true) == .pilot)
        #expect(AgentKind(id: "global-lead", isTask: false) == .general)
        #expect(AgentKind(id: "builder", isTask: true) == .builder)
    }

    @Test func codableAcceptsOldIDsAndWritesNewOnes() throws {
        let decoded = try JSONDecoder().decode([AgentKind].self, from: Data(#"["lead","global-lead","pilot"]"#.utf8))
        #expect(decoded == [.pilot, .general, .pilot])
        #expect(String(decoding: try JSONEncoder().encode([AgentKind.commander]), as: UTF8.self) == #"["commander"]"#)
    }

    @Test func guessingNeverMatchesWorkersAsTiers() {
        #expect(AgentKind.guessing(roleID: "tech-lead") == .pilot)
        #expect(AgentKind.guessing(roleID: "manager") == .pilot)
        #expect(AgentKind.guessing(roleID: "commander") == .commander)
        #expect(AgentKind.guessing(roleID: "qa-tester") == .checker)
        #expect(AgentKind.guessing(roleID: "developer") == .builder)
    }

    @Test func oldWorkflowStepsParseAsPilot() throws {
        let workflow = try YAMLDecoder().decode(WorkflowDefinition.self, from: """
            name: Old
            steps:
              - id: plan
                type: agent
                agent: lead
                next: end
            """)
        #expect(workflow.steps.first?.agent == .pilot)
        #expect(workflow.needsPlan)
        #expect(workflow.hasPilot)
        #expect(try ProjectConfigLoader.encodeYAML(workflow).contains("agent: pilot"))
    }

    @Test func roleModelsAndModesReadOldKeysAndWriteNewOnes() throws {
        let preferences = ProjectPreferences.parse("""
            role_models:
              lead: haiku
              global-lead: sonnet
            role_permission_modes:
              lead: auto
            """)
        #expect(preferences.model(for: .commander) == "haiku")
        #expect(preferences.model(for: .pilot) == "haiku")
        #expect(preferences.model(for: .general) == "sonnet")
        #expect(preferences.role(for: .pilot).permissionMode == .auto)
        #expect(preferences.usesLegacyAgentNames)

        let canonical = preferences.withCanonicalAgentNames
        #expect(canonical.roleModels == ["commander": "haiku", "pilot": "haiku", "general": "sonnet"])
        #expect(canonical.rolePermissionModes == ["commander": .auto, "pilot": .auto])
        #expect(!canonical.usesLegacyAgentNames)

        let changed = preferences.settingModel("opus", for: .pilot)
        #expect(changed.roleModels["pilot"] == "opus")
        #expect(changed.roleModels["commander"] == "haiku")
        #expect(changed.roleModels["lead"] == nil)
    }

    @Test func generalRoleReadsItsModelFromTheOldKey() {
        let preferences = ProjectPreferences(roleModels: ["global-lead": "haiku"])
        #expect(preferences.generalRole.model == "haiku")
        #expect(preferences.generalRole.name == "General")
        #expect(ProjectPreferences(roleModels: ["general": "sonnet", "global-lead": "haiku"]).generalRole.model == "sonnet")
    }

    @Test func permissionProfilesUseTierIDsAndFallBackToLead() throws {
        #expect(PermissionsConfig.builtIn.map(\.id).contains("commander"))
        #expect(PermissionsConfig.builtIn.map(\.id).contains("pilot"))
        #expect(!PermissionsConfig.builtIn.map(\.id).contains("lead"))
        #expect(AgentKind.general.permissionProfileID == "general")

        let config = try YAMLDecoder().decode(PermissionsConfig.self, from: """
            profiles:
              - id: lead
                name: Lead
                edit_files: never
                run_shell: ask
              - id: global_lead
                name: Global Lead
                edit_files: allow
            """)
        #expect(config.profile("pilot")?.id == "lead")
        #expect(config.profile("commander")?.level(.runShell) == .ask)
        #expect(config.generalPolicy().profile.level(.editFiles) == .allow)
        #expect(config.resolve(for: .pilot, readOnly: true).id == "lead")
        #expect(config.usesLegacyAgentNames)

        let canonical = config.withCanonicalAgentNames
        #expect(canonical.profiles.map(\.id) == ["commander", "pilot", "general"])
        #expect(canonical.profiles.map(\.name) == ["Commander", "Pilot", "General"])
        #expect(canonical.profile("pilot")?.level(.runShell) == .ask)
        #expect(!canonical.usesLegacyAgentNames)
    }

    @Test func docReadersAcceptLeadsAndMeanEveryTier() throws {
        let entry = try YAMLDecoder().decode(DocEntry.self, from: "title: Plan\nreaders: leads\n")
        #expect(entry.readers == .commanders)
        #expect(AgentKind.chatOwners.allSatisfy { entry.readers.includes($0) })
        #expect(!entry.readers.includes(.builder))
        #expect(DocReaders.roles(["lead"]).includes(.commander))
        #expect(try ProjectConfigLoader.encodeYAML(entry.readers).contains("commanders"))
    }

    @Test func builtInRolesKeepTheirPowers() {
        for kind in [AgentKind.commander, .pilot] {
            let role = kind.builtInRole
            #expect(role.id == kind.rawValue && role.name == kind.name)
            #expect(role.canSpawn && !role.editsCode)
            #expect(role.kind == kind)
        }
        #expect(AgentKind.general.builtInRole.kind == .general)
        #expect(AgentKind.general.builtInRole.editsCode)
    }
}
