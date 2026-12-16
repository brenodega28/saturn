import Foundation
import Testing
import Yams
@testable import SaturnCore

@Suite struct PermissionModeTests {
    @Test func modesMapToClaudeFlagsTitlesAndDetails() {
        #expect(PermissionMode.allCases.map(\.rawValue) == ["supervised", "auto_accept_edits", "auto", "full_access"])
        #expect(PermissionMode.allCases.map(\.claudeFlag) == ["default", "acceptEdits", "auto", "bypassPermissions"])
        #expect(PermissionMode.allCases.map(\.launchFlag) == ["dontAsk", "acceptEdits", "auto", "bypassPermissions"])
        #expect(PermissionMode.allCases.map(\.title) == ["Supervised", "Auto-accept edits", "Auto", "Full access"])
        #expect(PermissionMode.allCases.map(\.detail) == [
            "Ask before commands and file changes.",
            "Auto-approve edits, ask before other actions.",
            "Claude approves routine actions; others still ask.",
            "Allow commands and edits without prompts.",
        ])
        #expect(PermissionMode.standard == .auto)
    }

    @Test func fallbackStepsDownOneLevelAtATime() {
        #expect(PermissionMode.fullAccess.fallback == .auto)
        #expect(PermissionMode.auto.fallback == .supervised)
        #expect(PermissionMode.supervised.fallback == nil)
        #expect(PermissionMode.autoAcceptEdits.fallback == nil)

        var chain: [PermissionMode] = [.fullAccess]
        while let next = chain.last?.fallback { chain.append(next) }
        #expect(chain == [.fullAccess, .auto, .supervised])
    }

    @Test func refusalIsDetectedFromTheStartedModeOrTheExitMessage() {
        #expect(PermissionMode.auto.refused(byStartedMode: "default"))
        #expect(PermissionMode.fullAccess.refused(byStartedMode: "default"))
        #expect(!PermissionMode.auto.refused(byStartedMode: "auto"))
        #expect(!PermissionMode.fullAccess.refused(byStartedMode: "bypassPermissions"))
        #expect(!PermissionMode.auto.refused(byStartedMode: nil))
        #expect(!PermissionMode.supervised.refused(byStartedMode: "default"))
        #expect(!PermissionMode.autoAcceptEdits.refused(byStartedMode: "default"))

        #expect(PermissionMode.auto.refused(byExitMessage: "Error: auto mode is not available for your plan"))
        #expect(PermissionMode.fullAccess.refused(byExitMessage: "bypassPermissions mode is disabled by your settings"))
        #expect(!PermissionMode.auto.refused(byExitMessage: "Error: network unreachable"))
        #expect(!PermissionMode.supervised.refused(byExitMessage: "auto mode is disabled"))

        #expect(PermissionMode.auto.fallbackNotice(reason: "it started in default mode instead")
            == "Running in Supervised mode: Claude Code refused Auto (it started in default mode instead).")
    }

    @Test func profilesWithoutAModeLoadAsAutoAndRoundTrip() throws {
        let old = try YAMLDecoder().decode(AgentProfile.self, from: "name: Django Builder\nkind: builder\n")
        #expect(old.permissionMode == .auto)

        let set = try YAMLDecoder().decode(AgentProfile.self, from: "name: Careful\nkind: checker\npermission_mode: auto_accept_edits\n")
        #expect(set.permissionMode == .autoAcceptEdits)

        for mode in PermissionMode.allCases {
            var profile = old
            profile.permissionMode = mode
            let yaml = try ProjectConfigLoader.encodeYAML(profile)
            #expect(yaml.contains("permission_mode: \(mode.rawValue)"))
            #expect(try YAMLDecoder().decode(AgentProfile.self, from: yaml).permissionMode == mode)
        }

        #expect(throws: (any Error).self) { try YAMLDecoder().decode(AgentProfile.self, from: "name: X\nkind: builder\npermission_mode: yolo\n") }
    }

    @Test func roleDefinitionsDefaultToAutoAndRoundTrip() throws {
        #expect(AgentKind.allCases.allSatisfy { $0.builtInRole.permissionMode == .auto })
        let old = try YAMLDecoder().decode(RoleDefinition.self, from: "name: Builder\n")
        #expect(old.permissionMode == .auto)
        let full = try YAMLDecoder().decode(RoleDefinition.self, from: "name: Builder\npermission_mode: full_access\n")
        #expect(full.permissionMode == .fullAccess)
        let yaml = try YAMLEncoder().encode(full)
        #expect(yaml.contains("permission_mode: full_access"))
        #expect(try YAMLDecoder().decode(RoleDefinition.self, from: yaml) == full)
    }

    @Test func builtInRoleModesComeFromProjectPreferences() throws {
        let preferences = ProjectPreferences().settingPermissionMode(.supervised, for: .checker)
        #expect(preferences.role(for: .checker).permissionMode == .supervised)
        #expect(preferences.role(for: .builder).permissionMode == .auto)

        let yaml = try PermissionModeEdit.settingRoleMode(.fullAccess, for: .pilot, inPreferences: try ProjectConfigLoader.encodeYAML(preferences))
        let decoded = ProjectPreferences.parse(yaml)
        #expect(decoded.role(for: .pilot).permissionMode == .fullAccess)
        #expect(decoded.role(for: .checker).permissionMode == .supervised)
        #expect(ProjectPreferences.parse("branch_prefix: crew\n").role(for: .builder).permissionMode == .auto)
        #expect(ProjectPreferences.parse(try PermissionModeEdit.settingRoleMode(.auto, for: .checker, inPreferences: yaml)).rolePermissionModes[AgentKind.checker.rawValue] == nil)

        let profile = try PermissionModeEdit.settingProfileMode(.supervised, inProfile: "name: Django Builder\nkind: builder\nmodel: opus\n")
        let reloaded = try YAMLDecoder().decode(AgentProfile.self, from: profile)
        #expect(reloaded.permissionMode == .supervised && reloaded.model == "opus")
    }

    func launch(_ mode: PermissionMode, readOnly: Bool = false, extraAllowedTools: [String] = [], askTools: [String] = []) -> ClaudeLaunch {
        ClaudeLaunch(
            executable: URL(fileURLWithPath: "/bin/claude"), worktree: URL(fileURLWithPath: "/repo/.crew/dev"), session: .new("s-1"),
            model: "sonnet", systemPrompt: "prompt", environment: [:], readOnly: readOnly,
            extraArguments: ["--mcp-config", "/tmp/mcp.json"], extraAllowedTools: extraAllowedTools, askTools: askTools, mode: mode
        )
    }

    @Test func supervisedKeepsTodaysArgumentsExactly() {
        let extra = ["mcp__saturn__submit_result"]
        let today = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--model", "sonnet", "--permission-mode", "dontAsk", "--setting-sources", "project",
            "--tools", "Bash,Monitor,TaskStop,Skill,Read,Glob,Grep,Edit,MultiEdit,Write,NotebookEdit",
            "--settings", AgentPermissions.projectSkillsOnlySettings, "--append-system-prompt", "prompt",
            "--session-id", "s-1", "--mcp-config", "/tmp/mcp.json", "--allowedTools",
        ] + AgentPermissions.allowedTools(worktree: URL(fileURLWithPath: "/repo/.crew/dev")) + extra
        #expect(launch(.supervised, extraAllowedTools: extra).arguments == today)

        let readOnlyToday = Array(today.prefix(today.firstIndex(of: "--allowedTools")! + 1)) + AgentPermissions.readOnlyAllowedTools() + extra
        #expect(launch(.supervised, readOnly: true, extraAllowedTools: extra).arguments == readOnlyToday)
    }

    @Test func otherModesPassClaudesOwnModeWithoutTheAllowList() throws {
        for mode in [PermissionMode.autoAcceptEdits, .auto, .fullAccess] {
            for readOnly in [false, true] {
                let arguments = launch(mode, readOnly: readOnly, extraAllowedTools: ["mcp__saturn__submit_result"] + AgentPermissions.artifactTools, askTools: AgentPermissions.webTools).arguments
                let flag = try #require(arguments.firstIndex(of: "--permission-mode"))
                #expect(arguments[flag + 1] == mode.claudeFlag, "\(mode)")
                #expect(arguments.contains("--allow-dangerously-skip-permissions") == (mode == .fullAccess), "\(mode)")
                #expect(!arguments.contains("dontAsk"))
                #expect(!arguments.contains { $0.hasPrefix("Bash(") || $0.hasPrefix("Edit(") || $0.hasPrefix("Write(") }, "\(mode) readOnly \(readOnly)")
                let tools = arguments[try #require(arguments.firstIndex(of: "--tools")) + 1]
                #expect(tools == "Bash,Monitor,TaskStop,Skill,Read,Glob,Grep,Edit,MultiEdit,Write,NotebookEdit,Artifact,ArtifactData,ArtifactComments,ArtifactCheck,WebFetch,WebSearch")
                let allowed = Array(arguments[(try #require(arguments.lastIndex(of: "--allowedTools")) + 1)...])
                #expect(allowed == ["mcp__saturn__submit_result"] + AgentPermissions.artifactTools)
            }
        }
        #expect(!launch(.auto).arguments.contains("--allowedTools"))
    }

    @Test func noPermissionModeFlagMeansAuto() throws {
        let arguments = ClaudeLaunch(
            executable: URL(fileURLWithPath: "/bin/claude"), worktree: URL(fileURLWithPath: "/repo"), session: .new("s"),
            model: "sonnet", systemPrompt: "", environment: [:]
        ).arguments
        #expect(arguments[try #require(arguments.firstIndex(of: "--permission-mode")) + 1] == "auto")
    }

    @Test func gitPushIsCaughtThroughEveryWrapper() {
        for command in [
            "git push", "git push origin HEAD", "git -C x push", "git -c a=b push --force", "sh -c 'git push'", "bash -lc \"git push origin main\"",
            "env X=1 git push", "X=1 git push", "cd a && git push", "ls; git push", "echo $(git push)", "sudo git push", "/usr/bin/git push",
            "timeout 5 git push", "nohup git push &", "eval git push", "echo main | xargs git push origin", "find . -maxdepth 0 -exec git push \\;",
            "command git push", "git --git-dir=.git push",
        ] {
            #expect(ShellRisk.pushesToGit(command), "\(command)")
        }
        for command in [
            "git status", "git commit -m 'never git push'", "git log --grep push", "echo git push", "git stash push", "printf 'git push'",
            "npm run push", "git add push.txt", "grep -r 'git push' .",
        ] {
            #expect(!ShellRisk.pushesToGit(command), "\(command)")
        }
    }

    @Test func shellRulesMatchTheMode() {
        let builder = PermissionPolicy(profile: PermissionsConfig().resolve(for: .builder), readOnly: false)
        #expect(ClaudeLaunch.shellRules(builder, mode: .supervised) == ClaudeLaunch.shellRules(builder))
        #expect(ClaudeLaunch.shellRules(builder, mode: .supervised, guarded: false) == ClaudeLaunch.shellRules(builder, guarded: false))
        #expect(ClaudeLaunch.askGuide(builder, mode: .supervised) == ClaudeLaunch.askGuide(builder))

        for mode in [PermissionMode.autoAcceptEdits, .auto, .fullAccess] {
            let rules = ClaudeLaunch.shellRules(builder, mode: mode)
            #expect(rules.contains("run the commands you need"))
            #expect(rules.contains("`git push` is never allowed"))
            #expect(rules.contains("may be held for the user’s OK"))
            #expect(!rules.contains("risky commands"))
            #expect(!rules.contains("need the user’s OK the first time"))
            #expect(rules.contains("Edit and Write tools"))
        }
        let checker = PermissionPolicy(profile: PermissionsConfig().resolve(for: .checker, readOnly: true), readOnly: true)
        #expect(!ClaudeLaunch.shellRules(checker, mode: .auto).contains("Edit and Write tools"))
        #expect(!ClaudeLaunch.shellRules(checker, mode: .auto).contains("Because you are read-only"))
        #expect(ClaudeLaunch.askGuide(builder, mode: .fullAccess) == nil)
        #expect(ClaudeLaunch.askGuide(builder, mode: .auto)?.contains("asks the user once in your chat") == true)
    }

    func first(_ value: JSONValue?) -> JSONValue? {
        if case .array(let items)? = value { items.first } else { nil }
    }

    @Test func hooksGuardBashAndRouteClaudesAsksOutsideSupervised() throws {
        let url = URL(string: "http://localhost/hook")!
        let policy = PermissionPolicy(profile: PermissionsConfig().resolve(for: .builder), readOnly: false)
        for mode in [PermissionMode.autoAcceptEdits, .auto, .fullAccess] {
            let hooks = try #require(AgentRuntime.hookSettings(checks: nil, policy: policy, mode: mode, url: url))
            #expect(first(hooks["PreToolUse"])?["matcher"]?.string == "Bash|Monitor")
            #expect(first(first(hooks["PermissionRequest"])?["hooks"])?["url"]?.string == url.absoluteString)
        }
        let supervised = try #require(AgentRuntime.hookSettings(checks: nil, policy: policy, mode: .supervised, url: url))
        #expect(supervised == AgentRuntime.hookSettings(checks: nil, policy: policy, url: url))
        #expect(supervised["PermissionRequest"] == nil)
    }
}

@MainActor
@Suite(.serialized) struct PermissionModeRuntimeTests {
    static func bash(_ command: String) -> JSONValue {
        .object(["hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"), "tool_input": .object(["command": .string(command)])])
    }

    static func ask(_ tool: String, _ input: [String: JSONValue]) -> JSONValue {
        .object(["hook_event_name": .string("PermissionRequest"), "tool_name": .string(tool), "tool_input": .object(input)])
    }

    func spawn(_ kind: AgentKind, in harness: AgentHarness, mode: PermissionMode? = nil) async throws -> AgentSession {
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

    @Test func gitPushIsDeniedInEveryModeWithANeverPushReason() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        var permissions = PermissionsConfig()
        let developer = try #require(permissions.profiles.firstIndex { $0.id == "developer" })
        permissions.profiles[developer].levels[.gitPush] = .allow
        try ProjectConfigLoader.write(permissions, repository: harness.repo.root)

        for mode in PermissionMode.allCases {
            let builder = try await spawn(.builder, in: harness, mode: mode)
            for command in ["git push", "git -C x push origin main", "sh -c 'git push'", "env X=1 git push", "cd a && git push"] {
                let reply = await harness.runtime.handleHook(Self.bash(command), agentID: builder.id)
                #expect(reply["hookSpecificOutput"]?["permissionDecision"]?.string == "deny", "\(mode) \(command)")
                #expect(reply["hookSpecificOutput"]?["permissionDecisionReason"]?.string == AgentRuntime.neverPushReason, "\(mode) \(command)")
            }
            #expect(AgentRuntime.neverPushReason.contains("Never push"))
        }
        #expect(try harness.database.openChatRequests(projectId: try #require(harness.project.id)).isEmpty)
    }

    @Test func outsideSupervisedOrdinaryCommandsGetNoDecisionFromSaturn() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        for mode in [PermissionMode.autoAcceptEdits, .auto, .fullAccess] {
            let builder = try await spawn(.builder, in: harness, mode: mode)
            for command in ["git status", "git commit -m x", "rm -rf build", "curl -sI https://example.com", "npm install left-pad", "chmod +x script.sh", "mv a b"] {
                #expect(await harness.runtime.handleHook(Self.bash(command), agentID: builder.id) == .object([:]), "\(mode) \(command)")
            }
        }
        #expect(try harness.database.openChatRequests(projectId: try #require(harness.project.id)).isEmpty)
    }

    @Test func anAutoCheckerIsNotEscalatedForBeingReadOnly() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        let checker = try await spawn(.checker, in: harness)
        #expect(checker.agent.readOnly)

        for command in ["mv a b", "echo hi > notes.txt", "kill 1234"] {
            #expect(await harness.runtime.handleHook(Self.bash(command), agentID: checker.id) == .object([:]), "\(command)")
        }
        let edit: JSONValue = .object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Edit"), "tool_input": .object(["file_path": .string("tests/test_x.py")]),
        ])
        #expect(await harness.runtime.handleHook(edit, agentID: checker.id) == .object([:]))

        let setup = try harness.runtime.turnSetup(for: checker.agent)
        #expect(setup.mode == .auto)
        #expect(setup.systemPrompt.contains("a read-only agent run by Saturn"))
        #expect(setup.systemPrompt.contains("never edit, create or delete files"))
        #expect(setup.systemPrompt.contains("`git push` is never allowed"))
        #expect(!setup.systemPrompt.contains("Because you are read-only"))
        #expect(try harness.database.openChatRequests(projectId: try #require(harness.project.id)).isEmpty)
    }

    @Test func claudesOwnAsksBecomeOneHeldRequestThatIsRememberedForTheChat() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        let projectId = try #require(harness.project.id)
        let builder = try await spawn(.builder, in: harness, mode: .autoAcceptEdits)
        let other = try await spawn(.builder, in: harness, mode: .autoAcceptEdits)

        let first = await harness.runtime.handleHook(Self.ask("Bash", ["command": .string("touch made.txt")]), agentID: builder.id)
        #expect(first["hookSpecificOutput"]?["hookEventName"]?.string == "PermissionRequest")
        #expect(first["hookSpecificOutput"]?["decision"]?["behavior"]?.string == "deny")
        #expect(first["hookSpecificOutput"]?["decision"]?["message"]?.string == AgentRuntime.askedReason)

        let again = await harness.runtime.handleHook(Self.ask("Bash", ["command": .string("touch made.txt")]), agentID: builder.id)
        #expect(again["hookSpecificOutput"]?["decision"]?["message"]?.string == AgentRuntime.waitingReason)
        let items = try harness.database.openChatRequests(projectId: projectId).filter { $0.kind == .permission }
        let item = try #require(items.first)
        #expect(items.count == 1)
        #expect(item.title.contains("touch made.txt"))
        #expect(item.body.contains("Agents in Auto-accept edits mode need your OK"))

        try harness.runtime.answerPermission(requestId: try #require(item.id), allow: true)
        try await waitUntil { builder.transcript.entries.contains { if case .user(let text) = $0.content { text.contains("The user allowed you") } else { false } } }
        let allowed = await harness.runtime.handleHook(Self.ask("Bash", ["command": .string("touch other.txt")]), agentID: builder.id)
        #expect(allowed["hookSpecificOutput"]?["decision"]?["behavior"]?.string == "allow")

        let stranger = await harness.runtime.handleHook(Self.ask("Bash", ["command": .string("touch made.txt")]), agentID: other.id)
        #expect(stranger["hookSpecificOutput"]?["decision"]?["behavior"]?.string == "deny")

        let web = await harness.runtime.handleHook(Self.ask("WebFetch", ["url": .string("https://example.com")]), agentID: builder.id)
        #expect(web["hookSpecificOutput"]?["decision"]?["behavior"]?.string == "deny")
        let mcp = AgentRuntime.nativeNeeds(tool: "mcp__other__thing", input: .object([:]), directory: nil)
        #expect(mcp.needs.map(\.rule) == ["use mcp__other__thing"])
    }

    @Test func launchesUseTheProfileOrRoleMode() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        try harness.setPermissionMode(.fullAccess, for: [.checker])
        let builder = try await spawn(.builder, in: harness)
        let supervised = try await spawn(.builder, in: harness, mode: .supervised)
        let checker = try await spawn(.checker, in: harness)

        #expect(try harness.runtime.turnSetup(for: builder.agent).mode == .auto)
        #expect(try harness.runtime.turnSetup(for: supervised.agent).mode == .supervised)
        #expect(try harness.runtime.turnSetup(for: checker.agent).mode == .fullAccess)
        #expect(try harness.database.agent(id: supervised.id)?.permissionMode == .supervised)
        #expect(try harness.database.agent(id: builder.id)?.permissionMode == nil)
    }

    @Test func withoutAHookServerEveryAgentLaunchesSupervised() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        for mode in PermissionMode.allCases {
            let builder = try await spawn(.builder, in: harness, mode: mode)
            let setup = try harness.runtime.turnSetup(for: builder.agent)
            #expect(setup.mode == .supervised, "\(mode)")
            #expect(setup.hooks == nil)
        }
        let session = try await harness.spawn()
        try await waitUntil { session.agent.status == .idle }
        let launch = try #require(harness.launches().first)
        #expect(launch.contains("--permission-mode dontAsk"))
        #expect(launch.contains("Bash(git status:*)") && !launch.contains("Bash(git push"))
    }

    func notices(_ session: AgentSession) -> [(SaturnNotice, String?)] {
        session.transcript.entries.compactMap { entry in
            if case .notice(let notice, let detail) = entry.content { return (notice, detail) }
            return nil
        }
    }

    @Test func aRefusedAutoModeRestartsSupervisedWithANotice() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        try "auto\n".write(to: harness.bin.appending(path: "refuse-modes"), atomically: true, encoding: .utf8)

        let session = try await harness.spawn()
        try await waitUntil { session.agent.status == .idle && harness.launches().count == 2 }

        let launches = harness.launches()
        #expect(launches[0].contains("--permission-mode auto"))
        #expect(launches[1].contains("--permission-mode dontAsk"))
        #expect(launches[1].contains("Bash(git status:*)"))
        let lowered = notices(session).filter { $0.0 == .permissionModeLowered }
        #expect(lowered.count == 1)
        #expect(lowered.first?.1 == "Running in Supervised mode: Claude Code refused Auto (it started in default mode instead).")
        #expect(session.agent.lastError == nil)
        #expect(try harness.runtime.turnSetup(for: session.agent).mode == .supervised)
    }

    @Test func aRefusedFullAccessStepsDownThroughAutoToSupervised() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        try "bypassPermissions\nauto\n".write(to: harness.bin.appending(path: "refuse-modes"), atomically: true, encoding: .utf8)

        let session = try #require(try await harness.runtime.spawn(
            in: harness.project, kind: .builder, count: 1, git: harness.repo.git, task: "Add a world line to the README", permissionMode: .fullAccess
        ).first)
        try await waitUntil { session.agent.status == .idle && harness.launches().count == 3 }

        let modes = harness.launches().map { launch in
            launch.components(separatedBy: "--permission-mode ").last?.split(separator: " ").first.map(String.init)
        }
        #expect(modes == ["bypassPermissions", "auto", "dontAsk"])
        #expect(harness.launches()[0].contains("--allow-dangerously-skip-permissions"))
        #expect(notices(session).filter { $0.0 == .permissionModeLowered }.map(\.1) == [
            "Running in Auto mode: Claude Code refused Full access (it started in default mode instead).",
            "Running in Supervised mode: Claude Code refused Auto (it started in default mode instead).",
        ])
    }

    @Test func monitorFollowsBashSecurityRulesAndToolsGuide() throws {
        let policy = PermissionPolicy(profile: PermissionsConfig().resolve(for: .builder), readOnly: false)
        let push = JSONValue.object([
            "tool_name": .string("Monitor"),
            "tool_input": .object(["command": .string("git push origin main")]),
        ])
        #expect(AgentRuntime.pushesToGit(push))
        #expect(AgentRuntime.gitPushDenial(push, kind: .builder) != nil)
        #expect(AgentRuntime.gitPushDenial(push, kind: .commander) == nil)
        #expect(AgentRuntime.asksToPush(push, kind: .commander))

        let risky = try #require(policy.assess(tool: "Monitor", input: .object(["command": .string("rm -rf /tmp/nonexistent && sudo ls")])))
        #expect(risky.needs.contains { $0.capability == .riskyCommands })
        #expect(policy.allowsWithoutAsking(tool: "Monitor", input: .object(["command": .string("pytest -q")])))

        let hookURL = URL(string: "http://127.0.0.1:9999/hooks")!
        let supervisedHooks = AgentRuntime.hookSettings(checks: nil, policy: policy, mode: .supervised, url: hookURL)
        let supervisedMatcher = supervisedHooks?["PreToolUse"]?.array?.first?["matcher"]?.string ?? ""
        #expect(supervisedMatcher.contains("Bash") && supervisedMatcher.contains("Monitor"))

        let autoHooks = AgentRuntime.hookSettings(checks: nil, policy: policy, mode: .auto, url: hookURL)
        let autoMatcher = autoHooks?["PreToolUse"]?.array?.first?["matcher"]?.string ?? ""
        #expect(autoMatcher.contains("Bash") && autoMatcher.contains("Monitor"))

        let noShellProfile = PermissionProfileDefinition(id: "no-shell", name: "No shell", levels: [.runShell: .never])
        let noShellPolicy = PermissionPolicy(profile: noShellProfile, readOnly: true)
        let noShellLaunch = ClaudeLaunch(
            executable: URL(fileURLWithPath: "/bin/claude"), worktree: URL(fileURLWithPath: "/repo"), session: .new("s-1"),
            model: "sonnet", systemPrompt: "prompt", environment: [:], readOnly: true, permissions: noShellPolicy, mode: .supervised
        )
        let noShellTools = noShellLaunch.arguments[try #require(noShellLaunch.arguments.firstIndex(of: "--tools")) + 1]
            .split(separator: ",").map(String.init)
        #expect(!noShellTools.contains("Bash"))
        #expect(!noShellTools.contains("Monitor"))
        #expect(!noShellTools.contains("TaskStop"))
        #expect(!noShellLaunch.allowedTools.contains("TaskStop"))

        let monitorActivity = ToolActivity(id: "m1", name: "Monitor", input: .object(["command": .string("tail -f /tmp/test.log")]), isError: false)
        let stopActivity = ToolActivity(id: "s1", name: "TaskStop", input: .object(["task_id": .string("bg-1")]), isError: false)
        #expect(monitorActivity.target(relativeTo: nil) == "tail -f /tmp/test.log")
        #expect(stopActivity.target(relativeTo: nil) == "bg-1")

        #expect(AgentRunDriver.compactToolsGuide.contains("`Monitor`"))
        #expect(AgentRunDriver.compactToolsGuide.contains("`TaskStop`"))
        #expect(AgentRunDriver.compactToolsGuide.contains("Never wait on a background command"))
    }
}
