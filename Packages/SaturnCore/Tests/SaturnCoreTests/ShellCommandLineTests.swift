import Foundation
import Testing
@testable import SaturnCore

@Suite struct ShellCommandLineTests {
    @Test(arguments: [
        "echo a\r\ngit push",
        "echo 'a'\u{301}\ngit push",
        "echo \"\u{301}a\"; git push",
        "echo '👍'\u{1F3FD}; git push",
        "cat <<EOF\r\nhi\r\nEOF\r\ngit push",
        "cat <<'\u{E9}'\ne\u{301}\n'\n\u{E9}\ngit push",
    ])
    func readsTheCharactersAShellReads(_ line: String) {
        #expect(ShellRisk.pushesToGit(line))
    }

    @Test(arguments: [
        "echo $'\\''; git push",
        "$'git' push",
        "$'\\x67it' push",
        "$'\\147it' push",
        "$\"git\" push",
        "echo ${x:-$(git push)}",
        "echo ${x:-`git push`}",
        "echo ${x:-${y:-$(git push)}}",
        "echo \"${x:-$(git push)}\"",
        "echo ${x:-'}'}; git push",
        "echo ${x:-\"}\"}; git push",
        "echo ${x:-\\}}; git push",
        "echo \"${x:-\"a'b\"}\"; git push #'",
        "echo \"${x#'\"'}\"; git push",
        "echo ${ git push; }",
    ])
    func findsCommandsAroundQuotesAndParameters(_ line: String) {
        #expect(ShellRisk.pushesToGit(line))
    }

    @Test(arguments: [
        "echo $((1<<2))\ngit push",
        "((x=1<<2))\ngit push",
        "for ((i=0;i<1<<1;i++)); do :; done\ngit push",
        "echo $(case x in x) git push;; esac)",
        "echo $(if true; then case x in y) :;; (x) git push;; esac; fi)",
        "x=<(true) git push",
        "echo ${x:-<(git push)}",
        "cat <<E\nx\\\nE\n'\nE\ngit push #'",
        "echo $(cat <<E\nE); git push",
    ])
    func findsCommandsAfterShiftsCasesAndHeredocs(_ line: String) {
        #expect(ShellRisk.pushesToGit(line))
    }

    @Test(arguments: [
        "echo 'git push'",
        "echo $'a\\'; git push'",
        "echo \"${x:-git push}\"",
        "cat <<'E'\ngit push\nE",
        "cat <<E\r\ngit push\r\nE\r\n",
        "git status # git push",
        "echo $((1<<2)) git push",
    ])
    func leavesTextThatNeverRunsAlone(_ line: String) {
        #expect(!ShellRisk.pushesToGit(line))
    }

    @Test func keepsWordsAsWritten() {
        #expect(ShellCommandLine("echo ${S}/data ${S:-/tmp/x} 'é' \"$HOME\"").commands.map(\.words) == [["echo", "${S}/data", "${S:-/tmp/x}", "é", "$HOME"]])
        #expect(ShellCommandLine("echo hi 2>&1 > out.txt").commands.map(\.redirects) == [["out.txt"]])
    }
}

@MainActor @Suite struct HiddenPushHookTests {
    @Test(arguments: [PermissionMode.supervised, .auto])
    func aPushAfterAWindowsLineEndingIsDenied(_ mode: PermissionMode) async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let builder = try harness.database.insert(Agent(
            projectId: #require(harness.project.id), role: "builder", name: "Bo", worktreePath: harness.repo.root.path, status: .idle,
            model: "opus", task: "", permissionMode: mode, createdAt: .now, updatedAt: .now
        ))
        let reply = await harness.runtime.handleHook(.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"),
            "tool_input": .object(["command": .string("echo hi\r\ngit push")]), "cwd": .string(harness.repo.root.path),
        ]), agentID: try #require(builder.id))
        #expect(reply["hookSpecificOutput"]?["permissionDecision"]?.string == "deny")
    }
}
