import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct FullCommanderPermissionsTests {
    static let push = PermissionRoutingTests.bash("git push origin main")
    static let forbidden = ["never allowed", "saturn blocks it", "read-only", "never edit"]
    static let crewKinds: [AgentKind] = [.pilot, .builder, .checker, .merger]

    static func forbiddenPhrases(in text: String) -> [String] {
        forbidden.filter { text.lowercased().contains($0) }
    }

    @Test func pushAsksForTheCommanderAndGeneralButIsDeniedForTheCrew() {
        for kind in [AgentKind.commander, .general] {
            #expect(AgentRuntime.gitPushDenial(Self.push, kind: kind) == nil, "\(kind)")
            #expect(AgentRuntime.asksToPush(Self.push, kind: kind), "\(kind)")
        }
        for kind in Self.crewKinds + [nil] {
            let denial = AgentRuntime.gitPushDenial(Self.push, kind: kind)
            #expect(PermissionRoutingTests.decision(denial ?? .null) == "deny", "\(String(describing: kind))")
            #expect(PermissionRoutingTests.reason(denial ?? .null) == AgentRuntime.neverPushReason)
            #expect(!AgentRuntime.asksToPush(Self.push, kind: kind))
        }
        #expect(AgentRuntime.gitPushDenial(PermissionRoutingTests.bash("git status"), kind: .builder) == nil)
    }

    @Test func noBuiltInCapabilityIsNeverForTheCommanderOrGeneral() {
        let config = PermissionsConfig()
        for policy in [config.policy(for: .commander, readOnly: true, repository: "/r"), config.generalPolicy()] {
            #expect(PermissionCapability.allCases.allSatisfy { policy.level($0) != .never })
            #expect([PermissionCapability.editFiles, .runShell, .network].allSatisfy { policy.level($0) == .allow })
            #expect([PermissionCapability.gitPush, .installPackages, .riskyCommands].allSatisfy { policy.level($0) == .ask })
        }
        #expect(config.resolve(for: .general).levels == PermissionsConfig.commanderLevels)
        #expect(config.policy(for: .builder, readOnly: false, repository: "/r").level(.gitPush) == .never)
    }

    @Test func theCommanderAndGeneralNeverLaunchReadOnly() {
        var config = PermissionsConfig()
        for kind in [AgentKind.commander, .general] {
            #expect(!config.launchesReadOnly(kind, readOnly: true))
            #expect(!config.policy(for: kind, readOnly: true, repository: "/r").readOnly)
        }
        let index = config.profiles.firstIndex { $0.id == "commander" }!
        config.profiles[index].levels[.editFiles] = .never
        #expect(!config.launchesReadOnly(.commander, readOnly: true))
        #expect(config.launchesReadOnly(.pilot, readOnly: true))
        #expect(config.launchesReadOnly(.checker, readOnly: true))
    }

    @Test func theCommanderWritesSourceFilesInTheCheckoutWithoutAsking() {
        let policy = PermissionsConfig().policy(for: .commander, readOnly: true, repository: "/r")
        #expect(policy.writeGuard == .worktree)
        #expect(!policy.writeGuard.guardsSourceOnly)
        #expect(WriteGuard.for(.commander, readOnly: true, repository: "/r") == .worktree)
        #expect(WriteGuard.for(.general, readOnly: true, repository: "/r") == .worktree)
        let edit = policy.assess(tool: "Edit", input: .object(["file_path": .string("/r/Sources/App/a.swift")]), directory: "/r")
        #expect(edit?.needs.allSatisfy { policy.level($0.capability) == .allow } == true)
        for command in ["sed -i '' 's/a/b/' Sources/App/a.swift", "echo x > Sources/App/b.swift", "mv a.swift b.swift", "git commit -am fix"] {
            #expect(policy.shellNeeds(command, directory: "/r").allSatisfy { policy.level($0.capability) == .allow }, "\(command)")
        }
        #expect(policy.shellNeeds("echo x > ../elsewhere.txt", directory: "/r").map(\.capability) == [.riskyCommands])
    }

    @Test func theCommanderAndGeneralShellRulesAskToPushInEveryMode() {
        let config = PermissionsConfig()
        let commander = config.policy(for: .commander, readOnly: false, repository: "/r")
        for mode in PermissionMode.allCases {
            for (kind, policy) in [(AgentKind.commander, commander), (.general, config.generalPolicy())] {
                let rules = ClaudeLaunch.shellRules(policy, mode: mode, kind: kind)
                #expect(Self.forbiddenPhrases(in: rules).isEmpty, "\(kind) \(mode): \(rules)")
                #expect(!rules.contains(ClaudeLaunch.neverPushRule))
                #expect(rules.contains(mode.isSupervised ? "git push" : ClaudeLaunch.askPushRule))
            }
            for kind in [AgentKind.pilot, .builder] {
                let policy = config.policy(for: kind, readOnly: kind == .pilot, repository: "/r")
                let rules = ClaudeLaunch.shellRules(policy, mode: mode, kind: kind)
                #expect(rules.contains(mode.isSupervised ? "Never allowed" : ClaudeLaunch.neverPushRule), "\(kind) \(mode)")
            }
        }
        let builder = ClaudeLaunch.systemPrompt(agentName: "Builder", worktree: URL(filePath: "/w"), branch: "b",
                                                shellRules: ClaudeLaunch.shellRules(config.policy(for: .builder, readOnly: false, repository: "/w"), mode: .auto, kind: .builder))
        #expect(builder.contains(ClaudeLaunch.neverPushRule))
    }

    @Test func theCommanderAndGeneralPromptsDropTheReadOnlyWording() {
        let config = PermissionsConfig()
        let commander = ClaudeLaunch.delegatingSystemPrompt(
            agentName: "Commander", directory: URL(filePath: "/r"), canOpenWorktree: true,
            shellRules: ClaudeLaunch.shellRules(config.policy(for: .commander, readOnly: false, repository: "/r"), mode: .auto, kind: .commander)
        )
        let general = General.systemPrompt(
            agentName: "General", home: URL(filePath: "/Users/me"),
            shellRules: ClaudeLaunch.shellRules(config.generalPolicy(), mode: .auto, kind: .general), role: General.builtInRole
        )
        for prompt in [commander, general, AgentKind.commanderRolePrompt, AgentKind.commanderPrompt, General.prompt] {
            #expect(Self.forbiddenPhrases(in: prompt).isEmpty)
        }
        #expect(commander.contains("project checkout") && commander.contains("optional"))
        #expect(commander.contains("You do the work yourself, like Claude Code"))
        #expect(!commander.lowercased().contains("prefer handing"))
        #expect(AgentKind.chatOwnerPrompt.contains("You never edit code yourself."))
    }

    @Test func aCommanderPushShowsACardAndRunsOnceAllowedInEveryMode() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        let projectId = try #require(harness.project.id)

        for mode in PermissionMode.allCases {
            for kind in [AgentKind.commander, .general] {
                let session = try spawn(kind, in: harness, mode: mode)
                let reply = await harness.runtime.handleHook(Self.push, agentID: session.id)
                #expect(PermissionRoutingTests.reason(reply) == AgentRuntime.askedReason, "\(kind) \(mode)")
                let card = try #require(try harness.database.openChatRequests(projectId: projectId).first { $0.kind == .permission && $0.agentId == session.id })
                #expect(card.title.contains("push"))
                try harness.runtime.answerPermission(requestId: try #require(card.id), allow: true)
                let again = await harness.runtime.handleHook(PermissionRoutingTests.bash("git push origin feature"), agentID: session.id)
                #expect(PermissionRoutingTests.decision(again) == "allow", "\(kind) \(mode)")
            }
            for kind in Self.crewKinds {
                let session = try spawn(kind, in: harness, mode: mode)
                let reply = await harness.runtime.handleHook(Self.push, agentID: session.id)
                #expect(PermissionRoutingTests.decision(reply) == "deny", "\(kind) \(mode)")
                let reason = PermissionRoutingTests.reason(reply) ?? ""
                let expected = mode.isSupervised ? reason.contains("may never push") : reason == AgentRuntime.neverPushReason
                #expect(expected, "\(kind) \(mode): \(reason)")
            }
        }
    }

    @Test func theCommanderLaunchesWritableInTheCheckoutWithoutNeverPushWording() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try harness.supervise()
        let projectId = try #require(harness.project.id)
        let chat = try #require(try harness.database.insert(Chat(
            projectId: projectId, title: "Main", body: "", source: .chat, status: .running, kind: .chat, createdAt: .now, updatedAt: .now
        )).id)
        let commander = try harness.runtime.createChatOwner(in: harness.project, taskId: chat)
        let turn = try harness.runtime.turnSetup(for: commander.agent)
        #expect(!turn.readOnly)
        #expect(turn.permissions?.writeGuard == .worktree)
        let prompt = turn.systemPrompt.components(separatedBy: "Saturn gives you these tools").first ?? ""
        #expect(Self.forbiddenPhrases(in: prompt).isEmpty, "\(Self.forbiddenPhrases(in: prompt))")
        #expect(!prompt.contains(ClaudeLaunch.neverPushRule))

        let edit = JSONValue.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Write"),
            "tool_input": .object(["file_path": .string(harness.repo.root.appending(path: "Sources/New.swift").path)]),
        ])
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(edit, agentID: commander.id)) != "deny")
        let push = await harness.runtime.handleHook(Self.push, agentID: commander.id)
        #expect(PermissionRoutingTests.reason(push) == AgentRuntime.ownerChatReason)
        let card = try #require(try harness.database.chatMessages(taskId: chat).last { $0.kind == .permission })
        try harness.runtime.answerPermission(requestId: try #require(card.permissionRequestId), decision: .allow)
        #expect(PermissionRoutingTests.decision(await harness.runtime.handleHook(Self.push, agentID: commander.id)) == "allow")
    }

    func spawn(_ kind: AgentKind, in harness: AgentHarness, mode: PermissionMode) throws -> AgentSession {
        let now = Date()
        let projectId = try #require(harness.project.id)
        let existing = try harness.database.agents(inProject: projectId).count
        let agent = try harness.database.insert(Agent(
            projectId: projectId, role: kind.rawValue, name: "\(kind.name) \(existing + 1)",
            worktreePath: kind == .builder ? harness.repo.root.path : nil,
            status: .idle, model: kind.defaultModel, task: "", readOnly: kind != .builder,
            permissionMode: mode, createdAt: now, updatedAt: now
        ))
        return try #require(harness.runtime.session(for: agent))
    }
}
