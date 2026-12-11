import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct ProtectedChangePinTests {
    let workflows = WorkflowDriverTests()

    @Test func aBuilderThatChangesAProtectedFileGetsATestChangePin() async throws {
        let setup = try await workflows.makeSetup()
        defer { setup.harness.cleanUp() }
        try ProjectConfigLoader.write(ChecksConfig(protectedPaths: ["README.md"]), repository: setup.harness.repo.root)
        try "".write(to: setup.harness.bin.appending(path: "touch-readme"), atomically: true, encoding: .utf8)

        let run = try workflows.startRun(setup, crew: WorkflowHarness.buildersOnly)
        try await workflows.waitForHold(setup, run: run, .approval, timeout: .seconds(60))

        let pins = try await setup.harness.database.writer.read { db in try Pin.fetchAll(db) }
        let testChange = try #require(pins.first { $0.tags == [AgentWorkflowDriver.testChangeTag] })
        #expect(testChange.file == "README.md")
        #expect(testChange.title == "Test changed: README.md")
        #expect(testChange.runId == run.id)
        #expect(pins.filter { $0.tags == [AgentWorkflowDriver.testChangeTag] }.count == 1)
    }
}

@MainActor
@Suite(.serialized) struct AgentHookTests {
    func makeAgent(checks: ChecksConfig) async throws -> (AgentHarness, AgentSession, AgentWorkflowDriver) {
        let harness = try await AgentHarness.make()
        harness.runtime.gitProvider = { harness.repo.git }
        try ProjectConfigLoader.write(checks, repository: harness.repo.root)
        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.gitProvider = { harness.repo.git }
        try await driver.ensureServer()
        let session = try await harness.spawn()
        try await waitUntil { session.agent.status == .idle }
        return (harness, session, driver)
    }

    func post(_ input: JSONValue, to url: URL) async throws -> JSONValue {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(input.compactJSON.utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    @Test func protectedFilesThatExistOnTheBaseBranchCantBeEdited() async throws {
        let (harness, session, _) = try await makeAgent(checks: ChecksConfig(protectedPaths: ["README.md", "tests/**"]))
        defer { harness.cleanUp() }
        let server = try #require(harness.runtime.mcpServer)
        let url = server.hookURL(for: server.register(agent: session.id, tools: []))
        let worktree = try #require(session.agent.worktreeURL)

        let denied = try await post(.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Edit"),
            "tool_input": .object(["file_path": .string(worktree.appending(path: "README.md").path)]),
        ]), to: url)
        #expect(denied["hookSpecificOutput"]?["permissionDecision"] == .string("deny"))
        #expect(denied["hookSpecificOutput"]?["permissionDecisionReason"]?.string?.hasPrefix("README.md is a protected file") == true)

        let newTest = try await post(.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Write"),
            "tool_input": .object(["file_path": .string(worktree.appending(path: "tests/test_refund_cap.py").path)]),
        ]), to: url)
        #expect(newTest == .object([:]))

        let elsewhere = try await post(.object([
            "hook_event_name": .string("PreToolUse"), "tool_name": .string("Edit"),
            "tool_input": .object(["file_path": .string("/etc/hosts")]),
        ]), to: url)
        #expect(elsewhere == .object([:]))
    }

    @Test func failingEditChecksAreReportedBackAfterAnEdit() async throws {
        let (harness, session, _) = try await makeAgent(checks: ChecksConfig(checks: [
            CheckDefinition(name: "format", kind: .format, command: "echo 'README.md would be reformatted'; exit 1", onEdit: true),
        ]))
        defer { harness.cleanUp() }

        let reply = await harness.runtime.handleHook(.object(["hook_event_name": .string("PostToolUse"), "tool_name": .string("Edit")]), agentID: session.id)
        #expect(reply["decision"] == .string("block"))
        #expect(reply["reason"]?.string?.contains("README.md would be reformatted") == true)
    }

    @Test func theStopHookBlocksWhileChecksFailThenGivesUp() async throws {
        let (harness, session, _) = try await makeAgent(checks: ChecksConfig(checks: [
            CheckDefinition(name: "unit", kind: .test, command: "echo run >> \"$FAKE_DIR/stop-runs\"; grep -q world README.md && test -f done.txt"),
        ]))
        defer { harness.cleanUp() }
        let stop = { (active: Bool) in JSONValue.object(["hook_event_name": .string("Stop"), "stop_hook_active": .bool(active)]) }
        let worktree = try #require(session.agent.worktreeURL)
        let runs = { ((try? String(contentsOf: harness.bin.appending(path: "stop-runs"), encoding: .utf8)) ?? "").split(separator: "\n").count }
        try "hello\nworld\n".write(to: worktree.appending(path: "README.md"), atomically: true, encoding: .utf8)

        let first = await harness.runtime.handleHook(stop(false), agentID: session.id)
        #expect(first["decision"] == .string("block"))
        #expect(first["reason"]?.string?.hasPrefix("Don’t finish yet") == true)
        #expect(await harness.runtime.handleHook(stop(true), agentID: session.id)["decision"] == .string("block"))
        #expect(await harness.runtime.handleHook(stop(true), agentID: session.id) == .object([:]))

        #expect(runs() == 2)
        try "done\n".write(to: worktree.appending(path: "done.txt"), atomically: true, encoding: .utf8)
        #expect(await harness.runtime.handleHook(stop(false), agentID: session.id) == .object([:]))
        #expect(runs() == 3)
        #expect(await harness.runtime.handleHook(stop(false), agentID: session.id) == .object([:]))
        #expect(runs() == 3)
    }

    @Test func theStopHookSkipsAgentsThatChangedNothing() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.gitProvider = { harness.repo.git }
        try ProjectConfigLoader.write(ChecksConfig(checks: [CheckDefinition(name: "unit", kind: .test, command: "exit 1")]), repository: harness.repo.root)
        let projectId = try #require(harness.project.id)
        let worktree = try await harness.repo.manager.create(agent: "idle", slug: "nothing")
        let agent = try harness.database.insert(Agent(
            projectId: projectId, role: "claude-code", name: "Idle", worktreePath: worktree.path.path, branch: worktree.branch,
            status: .idle, baseBranch: "main", createdAt: .now, updatedAt: .now
        ))
        let reply = await harness.runtime.handleHook(.object(["hook_event_name": .string("Stop")]), agentID: try #require(agent.id))
        #expect(reply == .object([:]))
    }
}

@MainActor
@Suite(.serialized) struct HarnessHealthTests {
    @Test func runsEveryCheckInAFreshWorktreeAndCleansUp() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try ProjectConfigLoader.write(ChecksConfig(checks: [
            CheckDefinition(name: "readme", kind: .test, command: "test -f README.md"),
            CheckDefinition(name: "deps", kind: .lint, command: "test -d node_modules || { echo 'node_modules missing'; exit 1; }"),
        ]), repository: harness.repo.root)

        let report = try await harness.runtime.checkHarness(of: harness.project, git: harness.repo.git)
        #expect(report.results.map(\.status) == [.passed, .failed])
        #expect(report.problems.count == 1)
        #expect(report.problems.first?.hasPrefix("deps failed (exit 1) on a clean checkout") == true)
        let worktrees = try await harness.repo.git.run(["worktree", "list"], in: harness.repo.root)
        #expect(!worktrees.contains(AgentRuntime.healthWorktreeName))
    }

    @Test func flagsAProjectWithoutChecksOrTests() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let empty = try await harness.runtime.checkHarness(of: harness.project, git: harness.repo.git)
        #expect(empty.problems.first?.hasPrefix("No checks are set up") == true)

        try ProjectConfigLoader.write(ChecksConfig(checks: [CheckDefinition(name: "lint", kind: .lint, command: "true")]), repository: harness.repo.root)
        let lintOnly = try await harness.runtime.checkHarness(of: harness.project, git: harness.repo.git)
        #expect(lintOnly.problems == ["No check of kind test, so agents’ work isn’t verified by tests."])
    }
}
