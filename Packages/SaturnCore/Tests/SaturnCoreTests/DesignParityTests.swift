import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct AgentControlTests {
    @Test func pauseAllPausesWorkingAndQueuedAgents() async throws {
        let harness = try await AgentHarness.make(mode: "slow")
        defer { harness.cleanUp() }
        var settings = ProjectSettings()
        settings.maxConcurrentAgents = 1
        try harness.database.updateSettings(settings, forProject: try #require(harness.project.id))
        let first = try await harness.spawn("Dev 1")
        let second = try await harness.spawn("Dev 2")
        try await waitUntil { first.isRunning && second.isQueued }

        #expect(try harness.runtime.pauseAll(inProject: try #require(harness.project.id)) == 2)
        try await waitUntil { first.agent.status == .paused && second.agent.status == .paused }
        #expect(!second.isQueued)
    }
}

@MainActor
@Suite(.serialized) struct ConflictResolutionTests {
    func makeConflict() async throws -> (AgentHarness, AgentWorkflowDriver, Run, AgentSession, AgentSession) {
        let harness = try await AgentHarness.make()
        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.gitProvider = { harness.repo.git }
        driver.pollInterval = .milliseconds(15)
        let projectId = try #require(harness.project.id)
        let task = try harness.database.insert(Chat(projectId: projectId, title: "Greeting", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now))
        let taskId = try #require(task.id)
        let run = try harness.database.insert(Run(projectId: projectId, taskId: taskId, workflow: "w", status: .waitingOnYou, startedAt: .now, title: "Greeting"), state: RunEngineState())
        var sessions: [AgentSession] = []
        for (index, text) in ["hello from A", "hello from B"].enumerated() {
            let session = try await harness.runtime.createRunAgent(in: harness.project, kind: .builder, name: "Dev \(index + 1)", runId: try #require(run.id), runStepId: nil, planTaskId: "t\(index)", task: "Greeting", git: harness.repo.git)
            let worktree = try #require(session.agent.worktreeURL)
            try "\(text)\n".write(to: worktree.appending(path: "README.md"), atomically: true, encoding: .utf8)
            try await harness.repo.git.run(["commit", "-qam", "Change greeting"], in: worktree)
            sessions.append(session)
        }
        return (harness, driver, run, sessions[0], sessions[1])
    }

    @Test func keepingOneSideResolvesTheConflict() async throws {
        let (harness, driver, run, first, second) = try await makeConflict()
        defer { harness.cleanUp() }
        let conflict = MergeConflict(branch: try #require(first.agent.branch), other: try #require(second.agent.branch), otherIsBase: false, paths: ["README.md"])

        try await driver.keep(conflict.branch, resolving: conflict, in: run)
        let loserWorktree = try #require(second.agent.worktreeURL)
        #expect(try String(contentsOf: loserWorktree.appending(path: "README.md"), encoding: .utf8) == "hello from A\n")
        let merge = try await harness.repo.git.execute(["merge-tree", "--write-tree", conflict.branch, conflict.other], in: harness.repo.root)
        #expect(merge.succeeded)
    }

    @Test func askingToCombineStagesTheMergeForTheAuthor() async throws {
        let (harness, driver, run, first, second) = try await makeConflict()
        defer { harness.cleanUp() }
        let conflict = MergeConflict(branch: try #require(first.agent.branch), other: try #require(second.agent.branch), otherIsBase: false, paths: ["README.md"])

        #expect(try await driver.askToCombine(conflict, in: run) == "Dev 1")
        let worktree = try #require(first.agent.worktreeURL)
        let unmerged = try await harness.repo.git.run(["diff", "--name-only", "--diff-filter=U"], in: worktree)
        #expect(unmerged.contains("README.md"))
        try await waitUntil { harness.launches().count == 1 }
        #expect(first.transcript.entries.contains { if case .user(let text) = $0.content { text.contains("# Resolve a merge conflict") } else { false } })
    }
}

@Suite struct PermissionPolicyTests {
    func profile(_ levels: [PermissionCapability: PermissionLevel]) -> PermissionProfileDefinition {
        PermissionProfileDefinition(id: "p", name: "Custom", levels: levels)
    }

    @Test func levelsShapeTheCommandsAndTools() {
        let developer = PermissionPolicy(profile: PermissionsConfig().resolve(for: .builder), readOnly: false)
        #expect(developer.profile.id == "developer")
        #expect(developer.commands.contains("pytest"))
        #expect(!developer.commands.contains("npm install"))
        #expect(!developer.commands.contains("git push"))

        let pusher = PermissionPolicy(profile: profile([.editFiles: .allow, .runShell: .ask, .installPackages: .allow, .gitPush: .allow]), readOnly: false)
        #expect(pusher.commands.contains("git status") && !pusher.commands.contains("pytest"))
        #expect(pusher.commands.contains("npm install") && pusher.commands.contains("git push"))

        let quiet = PermissionPolicy(profile: profile([.editFiles: .ask, .runShell: .never, .network: .ask]), readOnly: false)
        let launch = ClaudeLaunch(
            executable: URL(filePath: "/bin/claude"), worktree: URL(filePath: "/tmp"), session: .new("s"), model: "sonnet",
            systemPrompt: "", environment: [:], permissions: quiet, askTools: AgentPermissions.webTools + AgentPermissions.fileWritingTools,
            mode: .supervised
        )
        let arguments = launch.arguments
        let tools = arguments[arguments.firstIndex(of: "--tools")! + 1].split(separator: ",").map(String.init)
        #expect(!tools.contains("Bash"))
        #expect(tools.contains("Edit") && tools.contains("WebFetch"))
        let allowed = Set(arguments[(arguments.lastIndex(of: "--allowedTools")! + 1)...])
        #expect(allowed.isDisjoint(with: ["Edit", "WebFetch"]) && !allowed.contains { $0.hasPrefix("Edit(") })

        let reviewer = PermissionPolicy(profile: PermissionsConfig().resolve(for: nil, readOnly: true), readOnly: true)
        #expect(reviewer.level(.editFiles) == .never && !reviewer.commands.contains("npm ci"))
    }

    @Test func requestsAreClassifiedByCapability() {
        let policy = PermissionPolicy(profile: profile([:]), readOnly: false)
        func capabilities(_ command: String) -> [PermissionCapability]? {
            policy.assess(tool: "Bash", input: .object(["command": .string(command)]))?.needs.map(\.capability)
        }
        #expect(capabilities("npm install left-pad") == [.installPackages])
        #expect(capabilities("git push origin HEAD") == [.gitPush])
        #expect(capabilities("curl https://x.dev") == [.network])
        #expect(capabilities("pytest -q") == [.runShell])
        #expect(capabilities("rm -rf build") == [.riskyCommands])
        let fetch = policy.assess(tool: "WebFetch", input: .object(["url": .string("https://docs.dev/a")]))
        #expect(fetch?.request == "https://docs.dev/a" && fetch?.needs.map(\.rule) == ["fetch from docs.dev"])
        #expect(policy.assess(tool: "Read", input: nil) == nil)
    }
}

@MainActor
@Suite(.serialized) struct PermissionRequestTests {
    @Test func askHoldsTheActionUntilTheUserAnswers() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try harness.supervise()
        let projectId = try #require(harness.project.id)
        let session = try await harness.spawn()
        try await waitUntil { session.agent.status == .idle }
        let install: JSONValue = .object(["hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"), "tool_input": .object(["command": .string("npm install left-pad")])])

        let first = await harness.runtime.handleHook(install, agentID: session.id)
        #expect(first["hookSpecificOutput"]?["permissionDecision"] == .string("deny"))
        let item = try #require(try harness.database.openChatRequests(projectId: projectId).first { $0.kind == .permission })
        #expect(item.title == "Dev 1 asks to install packages: `npm install left-pad`")
        let again = await harness.runtime.handleHook(install, agentID: session.id)
        #expect(again["hookSpecificOutput"]?["permissionDecisionReason"]?.string?.hasPrefix("Still waiting") == true)
        #expect(try harness.database.openChatRequests(projectId: projectId).count { $0.kind == .permission } == 1)

        try harness.runtime.answerPermission(requestId: try #require(item.id), allow: true)
        try await waitUntil { harness.launches().count == 2 }
        #expect(session.transcript.entries.contains { if case .user(let text) = $0.content { text.contains("The user allowed you to install packages") } else { false } })
        let allowed = await harness.runtime.handleHook(install, agentID: session.id)
        #expect(allowed["hookSpecificOutput"]?["permissionDecision"] == .string("allow"))
        #expect(try harness.database.openChatRequests(projectId: projectId).allSatisfy { $0.kind != .permission })
    }

    @Test func neverDeniesWithoutAsking() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try harness.supervise()
        let session = try await harness.spawn()
        try await waitUntil { session.agent.status == .idle }
        let push: JSONValue = .object(["hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"), "tool_input": .object(["command": .string("git push origin HEAD")])])
        let reply = await harness.runtime.handleHook(push, agentID: session.id)
        #expect(reply["hookSpecificOutput"]?["permissionDecision"] == .string("deny"))
        #expect(reply["hookSpecificOutput"]?["permissionDecisionReason"]?.string?.hasPrefix("Developer agents may never push") == true)
        #expect(try harness.database.openChatRequests(projectId: try #require(harness.project.id)).isEmpty)
        let test: JSONValue = .object(["hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"), "tool_input": .object(["command": .string("pytest -q")])])
        #expect(await harness.runtime.handleHook(test, agentID: session.id)["hookSpecificOutput"]?["permissionDecision"] == .string("allow"))
    }
}
