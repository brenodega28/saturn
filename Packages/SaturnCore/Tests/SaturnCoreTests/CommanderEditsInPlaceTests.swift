import Foundation
import Testing
@testable import SaturnCore

@MainActor @Suite struct CommanderEditsInPlaceTests {
    @Test func theCommanderAndGeneralDefaultsAllowEditsShellAndNetwork() {
        let config = PermissionsConfig()
        let commander = config.policy(for: .commander, readOnly: false, repository: "/r")
        let general = config.generalPolicy()
        for policy in [commander, general] {
            #expect(!policy.readOnly)
            #expect(policy.writeGuard == .worktree)
            #expect([PermissionCapability.editFiles, .runShell, .network].allSatisfy { policy.level($0) == .allow })
            #expect(policy.level(.installPackages) == .ask && policy.level(.riskyCommands) == .ask)
        }
        #expect(commander.profile.id == "commander")
        #expect(commander.level(.gitPush) == .ask)
        #expect(general.level(.gitPush) == .ask)
    }

    @Test func thePilotStaysReadOnlyWithTheSourceFilesGuard() {
        let config = PermissionsConfig()
        #expect(config.launchesReadOnly(.pilot, readOnly: true))
        let pilot = config.policy(for: .pilot, readOnly: true, repository: "/r")
        #expect(pilot.readOnly)
        #expect(pilot.writeGuard == .sourceFiles(repo: "/r"))
        #expect(pilot.profile.id == "pilot")
        #expect(pilot.profile.levels == PermissionsConfig.chatOwnerLevels)
        #expect([PermissionCapability.editFiles, .installPackages, .gitPush].allSatisfy { pilot.level($0) == .never })
    }

    @Test func onlyTheCommanderAndGeneralLaunchWritable() {
        let config = PermissionsConfig()
        #expect(!config.launchesReadOnly(.commander, readOnly: true))
        #expect(!config.launchesReadOnly(.general, readOnly: true))
        #expect(config.launchesReadOnly(.checker, readOnly: true))
        #expect(config.launchesReadOnly(.merger, readOnly: true))
        #expect(!config.launchesReadOnly(.builder, readOnly: false))
        #expect(WriteGuard.for(.commander, readOnly: false, repository: "/r") == .worktree)
        #expect(WriteGuard.for(.general, readOnly: false, repository: "/r") == .worktree)
        #expect(WriteGuard.for(.pilot, readOnly: true, repository: "/r") == .sourceFiles(repo: "/r"))
        #expect(WriteGuard.for(.checker, readOnly: true, repository: "/r") == .allFiles)
    }

    @Test func aUserCommanderProfileOverridesTheDefaults() {
        var config = PermissionsConfig()
        let index = config.profiles.firstIndex { $0.id == "commander" }!
        config.profiles[index].levels = PermissionsConfig.chatOwnerLevels
        #expect(config.resolve(for: .commander).level(.editFiles) == .never)
        #expect(!config.launchesReadOnly(.commander, readOnly: true))
        #expect(config.policy(for: .commander, readOnly: true, repository: "/r").writeGuard == .sourceFiles(repo: "/r"))
        #expect(config.policy(for: .commander, readOnly: true, repository: "/r").level(.editFiles) == .never)

        config.profiles[index].levels = [.editFiles: .allow, .runShell: .allow, .network: .ask, .installPackages: .never, .gitPush: .never, .riskyCommands: .ask]
        let policy = config.policy(for: .commander, readOnly: false, repository: "/r")
        #expect(policy.level(.network) == .ask && policy.level(.installPackages) == .never)
    }

    @Test func aUserGeneralProfileOverridesTheDefaults() {
        let custom = PermissionProfileDefinition(id: "general", name: "General", levels: [
            .editFiles: .ask, .runShell: .allow, .network: .allow, .installPackages: .ask, .gitPush: .never, .riskyCommands: .ask,
        ])
        let config = PermissionsConfig(profiles: PermissionsConfig.builtIn + [custom])
        #expect(config.generalPolicy().level(.editFiles) == .ask)
        #expect(config.generalPolicy().level(.gitPush) == .never)
    }

    @Test func theCommanderGuardLetsRepoChangesThroughAndAsksToPush() {
        let policy = PermissionsConfig().policy(for: .commander, readOnly: false, repository: "/r")
        func asks(_ command: String) -> [PermissionCapability] {
            policy.shellNeeds(command, directory: "/r").filter { policy.level($0.capability) != .allow }.map(\.capability)
        }
        #expect(asks("git checkout -b fix-docs").isEmpty)
        #expect(asks("sed -i '' 's/a/b/' README.md").isEmpty)
        #expect(asks("echo more >> README.md").isEmpty)
        #expect(asks("git commit -am wip").isEmpty)
        #expect(asks("git push origin main") == [.gitPush])
        #expect(policy.level(.gitPush) == .ask)
        #expect(asks("npm install left-pad") == [.installPackages])
        #expect(asks("git reset --hard HEAD~1") == [.riskyCommands])
    }

    @Test func theCommanderAndGeneralPromptsDelegateWithoutReadOnlyWording() {
        let rules = ClaudeLaunch.shellRules(PermissionsConfig().policy(for: .commander, readOnly: false, repository: "/r"))
        let commander = ClaudeLaunch.delegatingSystemPrompt(agentName: "Commander", directory: URL(filePath: "/r"), canOpenWorktree: true, shellRules: rules)
        let general = General.systemPrompt(agentName: "General", home: URL(filePath: "/Users/me"), shellRules: ClaudeLaunch.shellRules(PermissionsConfig().generalPolicy()), role: General.builtInRole)
        for prompt in [commander, general] {
            #expect(!prompt.lowercased().contains("read-only"))
            #expect(prompt.contains(ClaudeLaunch.delegateRule))
            #expect(prompt.contains("You do the work yourself, like Claude Code"))
            #expect(prompt.contains("create_task in Vibe mode, draft_spec otherwise"))
        }
        #expect(commander.contains(HandoffTool.openWorktree.qualifiedName) && commander.contains("optional"))
        #expect(!rules.contains(ClaudeLaunch.readOnlyWritesRule))
    }

    @Test func thePilotKeepsItsReadOnlyPromptAndRole() {
        let prompt = ClaudeLaunch.readOnlySystemPrompt(agentName: "Pilot", directory: URL(filePath: "/r"), canOpenWorktree: true)
        #expect(prompt.contains("a read-only agent run by Saturn"))
        #expect(prompt.contains("You start read-only and never edit"))
        #expect(!prompt.contains(ClaudeLaunch.delegateRule))
        #expect(AgentKind.pilot.builtInRole.prompt == AgentKind.chatOwnerPrompt)
        #expect(AgentKind.chatOwnerPrompt.contains("You never edit code yourself."))
        #expect(AgentKind.pilot.summary.hasSuffix("Read-only."))
        #expect(AgentKind.checker.summary.hasSuffix("Read-only."))
    }

    @Test func theCommanderRoleWorksItselfInsteadOfNeverEditing() {
        let role = AgentKind.commander.builtInRole
        #expect(role.prompt == AgentKind.commanderRolePrompt)
        #expect(!role.prompt.contains("never edit code yourself"))
        #expect(role.prompt.contains(AgentKind.liveWorkRule))
        #expect(!role.prompt.lowercased().contains("prefer"))
        #expect(!AgentKind.commander.summary.contains("Read-only"))
        #expect(!AgentKind.general.summary.contains("Read-only"))
        #expect(!RoleMigration.needsSkill(role))
    }

    @Test func aCommanderSessionEditsInItsCheckoutWhileAPilotStaysReadOnly() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try harness.supervise()
        let projectId = try #require(harness.project.id)
        let root = harness.repo.root
        func chat(_ kind: RequestKind) throws -> Int64 {
            try #require(try harness.database.insert(Chat(
                projectId: projectId, title: "Docs", body: "", source: .chat, status: .running, kind: kind, createdAt: .now, updatedAt: .now
            )).id)
        }
        let commander = try harness.runtime.createChatOwner(in: harness.project, taskId: try chat(.chat))
        let pilot = try harness.runtime.createChatOwner(in: harness.project, taskId: try chat(.task))
        #expect(commander.agent.kind == .commander && pilot.agent.kind == .pilot)

        let turn = try harness.runtime.turnSetup(for: commander.agent)
        #expect(!turn.readOnly)
        #expect(realPath(of: turn.directory) == realPath(of: root))
        let policy = try #require(turn.permissions)
        #expect(policy.writeGuard == .worktree && policy.level(.editFiles) == .allow)
        let systemPrompt = turn.systemPrompt.components(separatedBy: "Saturn gives you these tools").first ?? ""
        #expect(!systemPrompt.lowercased().contains("read-only agent"))
        #expect(!systemPrompt.contains(ClaudeLaunch.readOnlyWritesRule))
        #expect(systemPrompt.contains(ClaudeLaunch.delegateRule))
        #expect(systemPrompt.contains(AgentKind.commanderRolePrompt.components(separatedBy: "\n").first!))

        let edit = JSONValue.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Edit"),
            "tool_input": .object(["file_path": .string(root.appending(path: "README.md").path)]),
        ])
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(edit, agentID: commander.id)) != "deny")
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(PermissionRoutingTests.bash("git checkout -b fix-docs"), agentID: commander.id)) == "allow")
        #expect(PermissionRoutingTests.reason(await harness.runtime.handleHook(PermissionRoutingTests.bash("git push origin main"), agentID: commander.id)) != AgentRuntime.neverPushReason)
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(PermissionRoutingTests.bash("npm install left-pad"), agentID: commander.id)) != "allow")

        let pilotTurn = try harness.runtime.turnSetup(for: pilot.agent)
        #expect(pilotTurn.readOnly)
        #expect(pilotTurn.permissions?.writeGuard == .sourceFiles(repo: root.path))
        #expect(pilotTurn.systemPrompt.contains("a read-only agent run by Saturn"))
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(edit, agentID: pilot.id)) == "deny")
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(PermissionRoutingTests.bash("git checkout -b fix-docs"), agentID: pilot.id)) != "allow")
    }
}
