import Foundation
import Testing
@testable import SaturnCore

@Suite struct ComputedCommandNameTests {
    @Test(arguments: [
        "g=git; $g push",
        "$x git push",
        "\"$g\" push",
        "${g} push",
        "$(echo git) push",
        "`echo git` push",
        "$HOME/bin/tool",
        "git $sub",
        "git $options push",
        "env A=1 $g push",
        "timeout 5 $g push",
        "sudo $g push",
        "echo main | xargs $g push",
        "find . -maxdepth 0 -exec $g push \\;",
        "bash -c '$g push'",
        "bash -c \"$line\"",
        "eval \"$line\"",
        "if true; then $g push; fi",
        "echo $($g push)",
        "a=(git push); \"${a[@]}\"",
        "a=($($g push))",
        "a=(x); $g push",
        "echo $(( $($g push) + 1 ))",
        "echo $((1+1)); $g push",
        "(($g push && echo ${x:-))} ); :)",
        "(($g push; echo '))' ); :)",
        "cat =($g push)",
        "a=(;\n$g push",
        "a=(\n$g push\n;)",
        "a=(x < y\n$g push\n)",
        "a=(\n$g push",
        "echo $('case' x; $g push )",
    ])
    func noticesNamesTheShellWorksOut(_ line: String) {
        #expect(ShellRisk.computesCommandName(line))
    }

    @Test(arguments: [
        "echo $HOME",
        "cd \"$dir\" && git -C \"$dir\" status",
        "PY=python3 make test",
        "x=$(date)",
        "echo $(( $a + 1 ))",
        "(( $a > 1 )) && ls",
        "x=$((${#a} + 1))",
        "a=(\"$x\" $y)",
        "a+=(\"$x\")",
        "a=(\n  \"$x\"\n  $y\n)\nls",
        "[[ $x == y ]] && ls",
        "for f in $files; do cat \"$f\"; done",
        "case $x in y) ls;; esac",
        "command -v $tool",
        "git commit -m \"$message\"",
        "echo '$g push'",
        "bash -c 'echo \"$1\"' _ a",
        "find . -name \"$pattern\"",
    ])
    func leavesVariablesElsewhereAlone(_ line: String) {
        #expect(!ShellRisk.computesCommandName(line))
    }
}

@MainActor @Suite struct ComputedCommandHookTests {
    private func builder(in harness: AgentHarness, mode: PermissionMode, kind: AgentKind = .builder) throws -> Int64 {
        let agent = try harness.database.insert(Agent(
            projectId: #require(harness.project.id), role: kind.rawValue, name: "Bo", worktreePath: harness.repo.root.path, status: .idle,
            model: "opus", task: "", permissionMode: mode, createdAt: .now, updatedAt: .now
        ))
        return try #require(agent.id)
    }

    private func decision(_ command: String, for agentID: Int64, in harness: AgentHarness) async -> String? {
        let reply = await harness.runtime.handleHook(.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"),
            "tool_input": .object(["command": .string(command)]), "cwd": .string(harness.repo.root.path),
        ]), agentID: agentID)
        return reply["hookSpecificOutput"]?["permissionDecision"]?.string
    }

    @Test(arguments: PermissionMode.allCases)
    func anApprovalCoversOnlyTheExactCommand(_ mode: PermissionMode) async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let projectID = try #require(harness.project.id)
        let id = try builder(in: harness, mode: mode)
        let approved = "t=swift; $t test"

        #expect(await decision(approved, for: id, in: harness) == "deny")
        #expect(await decision(approved, for: id, in: harness) == "deny")
        let request = try #require(try harness.database.openChatRequests(projectId: projectID).first)
        #expect(try harness.database.openChatRequests(projectId: projectID).count == 1)
        try harness.runtime.answerPermission(requestId: #require(request.id), allow: true)

        #expect(await decision(approved, for: id, in: harness) != "deny")
        #expect(await decision("t=git; $t push", for: id, in: harness) == "deny")
        #expect(try harness.database.openChatRequests(projectId: projectID).count == 1)
    }

    @Test func aRefusedCommandStaysRefused() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let projectID = try #require(harness.project.id)
        let id = try builder(in: harness, mode: .auto)
        #expect(await decision("$t push", for: id, in: harness) == "deny")
        let request = try #require(try harness.database.openChatRequests(projectId: projectID).first)
        try harness.runtime.answerPermission(requestId: #require(request.id), allow: false)
        #expect(await decision("$t push", for: id, in: harness) == "deny")
        #expect(try harness.database.openChatRequests(projectId: projectID).isEmpty)
    }

    @Test func aPlainPushBesideAVariableIsStillRefusedOutright() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let id = try builder(in: harness, mode: .auto)
        #expect(await decision("$t x; git push", for: id, in: harness) == "deny")
        #expect(try harness.database.openChatRequests(projectId: #require(harness.project.id)).isEmpty)
    }

    @Test func agentsAreToldToWriteNamesOut() {
        let policy = PermissionPolicy(profile: PermissionsConfig().resolve(for: .builder), readOnly: false)
        for mode in PermissionMode.allCases {
            #expect(ClaudeLaunch.shellRules(policy, mode: mode).contains(ClaudeLaunch.plainNamesRule))
        }
    }
}
