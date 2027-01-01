import Foundation

struct AgentHookState {
    var greenFingerprint: String?
    var stopBlocks = 0
}

extension AgentRunDriver: AgentHookSink {
    public func handleHook(_ input: JSONValue, from agentID: Int64) async -> JSONValue {
        await runtime.handleHook(input, agentID: agentID)
    }
}

extension AgentRuntime {
    nonisolated static let editingToolMatcher = "Edit|MultiEdit|Write|NotebookEdit"
    nonisolated static let maxStopBlocks = 2

    nonisolated static func hookSettings(checks: ChecksConfig?, policy: PermissionPolicy? = nil, mode: PermissionMode = .supervised, url: URL) -> JSONValue? {
        let hook = { (timeout: Int) -> JSONValue in
            .object(["type": .string("http"), "url": .string(url.absoluteString), "timeout": .number(Double(timeout))])
        }
        var events: [String: JSONValue] = [:]
        var guarded: [String] = []
        if checks?.protectedPaths.isEmpty == false { guarded += editingToolMatcher.split(separator: "|").map(String.init) }
        if !mode.isSupervised {
            guarded += AgentPermissions.shellTools
            events["PermissionRequest"] = .array([.object(["hooks": .array([hook(30)])])])
        } else if let policy {
            if policy.hasBash { guarded += AgentPermissions.shellTools }
            if policy.level(.editFiles) != .allow { guarded += AgentPermissions.fileWritingTools }
            if policy.level(.network) == .ask { guarded += AgentPermissions.webTools }
        }
        let matcher = guarded.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !matcher.isEmpty {
            events["PreToolUse"] = .array([.object(["matcher": .string(matcher.joined(separator: "|")), "hooks": .array([hook(30)])])])
        }
        guard let checks else { return events.isEmpty ? nil : .object(events) }
        if !checks.editChecks.isEmpty {
            let timeout = min(3600, checks.editChecks.reduce(0) { $0 + $1.timeoutMinutes * 60 } + 30)
            events["PostToolUse"] = .array([.object(["matcher": .string(editingToolMatcher), "hooks": .array([hook(timeout)])])])
        }
        if !checks.checks.isEmpty {
            let timeout = min(3600, checks.checks.reduce(0) { $0 + $1.timeoutMinutes * 60 } + 30)
            events["Stop"] = .array([.object(["hooks": .array([hook(timeout)])])])
        }
        return events.isEmpty ? nil : .object(events)
    }

    nonisolated static func shellDirectory(_ input: JSONValue, policy: PermissionPolicy) -> String? {
        guard case .sourceFiles(let repo) = policy.writeGuard,
              let tool = input["tool_name"]?.string, AgentPermissions.shellTools.contains(tool) else { return nil }
        return SourceTargets(repo: repo).shellDirectory(input["cwd"]?.string)
    }

    nonisolated static func sourceGuardedAllowance(_ input: JSONValue, policy: PermissionPolicy, directory: String) -> JSONValue {
        guard policy.writeGuard.guardsSourceOnly, let tool = input["tool_name"]?.string,
              policy.allowsWithoutAsking(tool: tool, input: input["tool_input"], directory: directory) else { return .object([:]) }
        return decision("allow")
    }

    nonisolated static func sourceGuardedAllowance(assessment: PermissionAssessment, policy: PermissionPolicy) -> JSONValue {
        guard policy.writeGuard.guardsSourceOnly,
              assessment.needs.allSatisfy({ $0.capability == .runShell && policy.level(.runShell) == .allow }) else { return .object([:]) }
        return decision("allow")
    }

    nonisolated static func checksGuide(_ checks: ChecksConfig) -> String? {
        var lines: [String] = []
        if !checks.checks.isEmpty {
            lines.append("Saturn runs these checks on your worktree before your work reaches review, and again when you end your turn: "
                + checks.checks.map { "\($0.name) (`\($0.command)`)" }.joined(separator: ", ") + ". Make them pass before you finish.")
        }
        if !checks.protectedPaths.isEmpty {
            lines.append("Existing files matching " + checks.protectedPaths.map { "`\($0)`" }.joined(separator: ", ")
                + " are protected: Saturn blocks edits to them. Add new test files instead of changing existing tests, and never disable or skip a test to make checks pass.")
        }
        return lines.isEmpty ? nil : "# Checks\n" + lines.joined(separator: "\n")
    }

    func handleHook(_ input: JSONValue, agentID: Int64) async -> JSONValue {
        if input["hookEventName"]?.string != nil {
            return await handleAntigravityHook(input, agentID: agentID)
        }
        guard let agent = try? database.agent(id: agentID), let project = try? database.project(id: agent.projectId) else { return .object([:]) }
        let config = ProjectConfigLoader.load(repository: project.filesRoot)
        let mode = permissionMode(for: agent, config: config, global: project.isGlobal)
        let directory = (agent.worktreeURL ?? project.url).path
        switch input["hook_event_name"]?.string {
        case "PreToolUse":
            let policy = permissionPolicy(for: agent, global: project.isGlobal, config: config, directory: directory)
            let kind = project.isGlobal ? .general : agent.kind
            let tool = input["tool_name"]?.string
            let isShell = tool.map { AgentPermissions.shellTools.contains($0) } ?? false
            let parsedCommands: [ShellCommandLine.Command]? = if isShell, let command = input["tool_input"]?["command"]?.string {
                ShellCommandLine(command).commands
            } else {
                nil
            }
            let pushesToGit = parsedCommands.map { ShellRisk.pushesToGit(commands: $0) } ?? false
            let shellDirectory = Self.shellDirectory(input, policy: policy) ?? directory

            if pushesToGit, !Self.mayAskToPush(kind) {
                guard mode.isSupervised, policy.level(.gitPush) == .never, let tool,
                      let assessment = await assessForHook(tool: tool, input: input["tool_input"], policy: policy, directory: shellDirectory, parsedCommands: parsedCommands),
                      assessment.needs.contains(where: { $0.capability == .gitPush }) else {
                    return Self.decision("deny", reason: Self.neverPushReason)
                }
                return (try? permissionDecision(tool: tool, assessment: assessment, agent: agent, policy: policy)) ?? .object([:])
            }

            if !agent.readOnly, let worktree = agent.worktreeURL, let checks = config.checks {
                let protected = await protectFiles(input, agent: agent, worktree: worktree, checks: checks)
                if protected != .object([:]) { return protected }
            }

            if let parsedCommands, ShellRisk.computesCommandName(commands: parsedCommands),
               case .deny(let reason) = computedCommandApproval(input, agent: agent) {
                return Self.decision("deny", reason: reason)
            }

            let asksToPush = Self.mayAskToPush(kind) && pushesToGit
            guard mode.isSupervised || asksToPush else {
                guard policy.writeGuard.guardsSourceOnly, isShell, let tool,
                      let assessment = await assessForHook(tool: tool, input: input["tool_input"], policy: policy, directory: shellDirectory, parsedCommands: parsedCommands) else {
                    return .object([:])
                }
                return Self.sourceGuardedAllowance(assessment: assessment, policy: policy)
            }

            guard let tool, agent.id != nil,
                  let assessment = await assessForHook(tool: tool, input: input["tool_input"], policy: policy, directory: shellDirectory, parsedCommands: parsedCommands) else {
                return .object([:])
            }
            return (try? permissionDecision(tool: tool, assessment: assessment, agent: agent, policy: policy)) ?? .object([:])
        case "PermissionRequest":
            return (try? nativePermissionDecision(input, agent: agent, mode: mode, directory: directory)) ?? .object([:])
        default:
            break
        }
        guard !agent.readOnly, let worktree = agent.worktreeURL, let checks = config.checks else { return .object([:]) }
        switch input["hook_event_name"]?.string {
        case "PostToolUse":
            return await checkAfterEdit(agent: agent, checks: checks)
        case "Stop":
            return await checkBeforeStopping(input, agent: agent, worktree: worktree, checks: checks)
        default:
            return .object([:])
        }
    }

    private func computedCommandApproval(_ input: JSONValue, agent: Agent) -> ApprovalOutcome {
        let line = input["tool_input"]?["command"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let need = PermissionNeed(capability: .riskyCommands, rule: "only this exact command: \(line)", command: line)
        return (try? requestApproval([need], request: line, agent: agent, asker: "Agents")) ?? .deny(Self.waitingReason)
    }

    private func assessForHook(
        tool: String,
        input: JSONValue?,
        policy: PermissionPolicy,
        directory: String?,
        parsedCommands: [ShellCommandLine.Command]?
    ) async -> PermissionAssessment? {
        if AgentPermissions.shellTools.contains(tool) {
            guard let command = input?["command"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else { return nil }
            let commands = parsedCommands ?? ShellCommandLine(command).commands
            if case .sourceFiles = policy.writeGuard {
                let needs = await policy.shellNeedsAsync(commands: commands, directory: directory)
                return PermissionAssessment(request: command, needs: needs)
            }
            let rawNeeds = ShellRisk.needs(ofCommands: commands, guard: policy.writeGuard, directory: directory)
            let allowedCommands = policy.commands
            let filtered = rawNeeds.filter { need in
                !policy.profile.extraCommands.contains { PermissionPolicy.matches(need.command, $0) }
                    && !(need.capability == .runShell && allowedCommands.contains { PermissionPolicy.matches(need.command, $0) })
            }
            return PermissionAssessment(request: command, needs: filtered)
        }
        return policy.assess(tool: tool, input: input, directory: directory)
    }

    private func permissionDecision(tool: String, assessment: PermissionAssessment, agent: Agent, policy: PermissionPolicy) throws -> JSONValue {
        guard agent.id != nil else { return .object([:]) }
        let shell = AgentPermissions.shellTools.contains(tool)
        if assessment.needs.isEmpty, AgentPermissions.fileWritingTools.contains(tool), policy.level(.editFiles) != .allow {
            return Self.decision("allow")
        }
        if let blocked = assessment.needs.first(where: { policy.level($0.capability) == .never }) {
            guard blocked.capability == .editFiles || (shell && blocked.capability != .runShell) else { return .object([:]) }
            return Self.decision("deny", reason: "\(policy.profile.name) agents may never \(blocked.capability.describe(blocked.command)). Find another way, or explain in your summary why it’s needed.")
        }
        let asks = assessment.needs.filter { policy.level($0.capability) == .ask }
        guard !asks.isEmpty else { return shell ? Self.decision("allow") : .object([:]) }
        switch try requestApproval(asks, request: assessment.request, agent: agent, asker: "\(policy.profile.name) agents") {
        case .allow(let reason): return Self.decision("allow", reason: reason)
        case .deny(let reason): return Self.decision("deny", reason: reason)
        }
    }

    private func protectFiles(_ input: JSONValue, agent: Agent, worktree: URL, checks: ChecksConfig) async -> JSONValue {
        guard let path = input["tool_input"]?["file_path"]?.string ?? input["tool_input"]?["notebook_path"]?.string,
              let relative = Self.relativePath(path, in: worktree),
              let pattern = checks.protectedPaths.first(where: { PathGlob($0).matches(relative) }),
              let project = try? database.project(id: agent.projectId), let git = projectGit(project), let base = agent.baseBranch else { return .object([:]) }
        let start = await ProtectedChanges.mergeBase(of: base, in: worktree, git: git)
        guard (try? await git.run(["cat-file", "-e", "\(start):\(relative)"], in: worktree)) != nil else { return .object([:]) }
        let reason = "\(relative) is a protected file (it matches “\(pattern)”), so Saturn blocked this edit. "
            + "Existing tests are read-only: add a new test file instead, or explain in your summary why this test is wrong."
        return .object(["hookSpecificOutput": .object([
            "hookEventName": .string("PreToolUse"),
            "permissionDecision": .string("deny"),
            "permissionDecisionReason": .string(reason),
        ])])
    }

    private func checkAfterEdit(agent: Agent, checks: ChecksConfig) async -> JSONValue {
        guard !checks.editChecks.isEmpty else { return .object([:]) }
        let report = CheckReport(agentName: agent.name, results: await runChecks(checks.editChecks, for: agent, label: "after-edit"))
        guard !report.passed else { return .object([:]) }
        return .object([
            "decision": .string("block"),
            "reason": .string("Saturn ran the edit checks after your change and they failed:\n\n" + report.failureDetails(outputLines: 30)),
        ])
    }

    private func checkBeforeStopping(_ input: JSONValue, agent: Agent, worktree: URL, checks: ChecksConfig) async -> JSONValue {
        guard let id = agent.id, !checks.checks.isEmpty, let project = try? database.project(id: agent.projectId),
              let git = projectGit(project), let base = agent.baseBranch else { return .object([:]) }
        var state = hookStates[id] ?? AgentHookState()
        if input["stop_hook_active"]?.bool != true { state.stopBlocks = 0 }
        defer { hookStates[id] = state }

        let start = await ProtectedChanges.mergeBase(of: base, in: worktree, git: git)
        let head = (try? await git.run(["rev-parse", "HEAD"], in: worktree))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let status = (try? await git.run(["status", "--porcelain"], in: worktree)) ?? ""
        if head == start && status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .object([:]) }
        let fingerprint = head + "\n" + status
        if state.greenFingerprint == fingerprint { return .object([:]) }
        guard state.stopBlocks < Self.maxStopBlocks else { return .object([:]) }

        let report = CheckReport(agentName: agent.name, results: await runChecks(checks.checks, for: agent, label: "before-stop"))
        if report.passed {
            state.greenFingerprint = fingerprint
            return .object([:])
        }
        state.stopBlocks += 1
        return .object([
            "decision": .string("block"),
            "reason": .string("Don’t finish yet: the project’s checks fail on your worktree.\n\n" + report.failureDetails(outputLines: 30)
                + "\n\nFix the code so they pass (don’t edit or skip existing tests), commit, then finish."),
        ])
    }

    func handleAntigravityHook(_ input: JSONValue, agentID: Int64) async -> JSONValue {
        guard let event = input["hookEventName"]?.string else { return .object([:]) }
        let normalized = Self.normalizeAntigravityHookInput(event: event, input: input)
        let response = await handleHook(normalized, agentID: agentID)
        return Self.translateAntigravityHookResponse(event: event, response: response)
    }

    nonisolated static func normalizeAntigravityHookInput(event: String, input: JSONValue) -> JSONValue {
        var normalized: [String: JSONValue] = ["hook_event_name": .string(event)]
        if let cwd = input["cwd"]?.string { normalized["cwd"] = .string(cwd) }
        if event == "Stop", let active = input["continuationActive"]?.bool {
            normalized["stop_hook_active"] = .bool(active)
        }
        if let toolCall = input["toolCall"], let name = toolCall["name"]?.string {
            let args = toolCall["args"]
            switch name {
            case "run_command":
                normalized["tool_name"] = .string("Bash")
                normalized["tool_input"] = .object(["command": args?["CommandLine"] ?? .string("")])
            case "write_file", "write_to_file":
                normalized["tool_name"] = .string("Write")
                let path = args?["Path"] ?? args?["TargetFile"] ?? .string("")
                let content = args?["Content"] ?? args?["CodeContent"] ?? .string("")
                normalized["tool_input"] = .object(["file_path": path, "content": content])
            case "edit_file", "replace_file_content", "multi_replace_file_content", "sed_file":
                normalized["tool_name"] = .string("Edit")
                let path = args?["Path"] ?? args?["TargetFile"] ?? .string("")
                normalized["tool_input"] = .object(["file_path": path])
            case "notebook_edit":
                normalized["tool_name"] = .string("NotebookEdit")
                let path = args?["Path"] ?? args?["NotebookPath"] ?? args?["TargetFile"] ?? .string("")
                normalized["tool_input"] = .object(["notebook_path": path])
            case "search_web":
                normalized["tool_name"] = .string("WebSearch")
                normalized["tool_input"] = .object(["query": args?["query"] ?? .string("")])
            case "read_url_content":
                normalized["tool_name"] = .string("WebFetch")
                normalized["tool_input"] = .object(["url": args?["Url"] ?? .string("")])
            default:
                normalized["tool_name"] = .string(name)
                if let args { normalized["tool_input"] = args }
            }
        }
        return .object(normalized)
    }

    nonisolated static func translateAntigravityHookResponse(event: String, response: JSONValue) -> JSONValue {
        switch event {
        case "PreToolUse":
            if let specific = response["hookSpecificOutput"],
               let decision = specific["permissionDecision"]?.string {
                var result: [String: JSONValue] = ["decision": .string(decision == "deny" ? "deny" : "allow")]
                if let reason = specific["permissionDecisionReason"]?.string {
                    result["reason"] = .string(reason)
                }
                return .object(result)
            }
            return .object(["decision": .string("allow")])
        case "Stop":
            if response["decision"]?.string == "block" {
                var result: [String: JSONValue] = ["decision": .string("continue")]
                if let reason = response["reason"]?.string {
                    result["reason"] = .string(reason)
                }
                return .object(result)
            }
            return .object(["decision": .string("allow")])
        default:
            return .object([:])
        }
    }

    nonisolated static func relativePath(_ path: String, in worktree: URL) -> String? {
        let root = realPath(of: worktree) + "/"
        let absolute = path.hasPrefix("/") ? URL(filePath: path) : worktree.appending(path: path)
        let resolved = realPath(of: absolute.deletingLastPathComponent()) + "/" + absolute.lastPathComponent
        guard resolved.hasPrefix(root) else { return nil }
        return String(resolved.dropFirst(root.count))
    }
}
