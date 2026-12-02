import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SATURN_REAL_CLAUDE"] == "1"), .serialized)
struct RealClaudePermissionModeTests {
    @MainActor struct Setup {
        let harness: AgentHarness
        let model: Process
        let log: URL

        func requests() -> String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }

        func cleanUp() {
            model.terminate()
            harness.cleanUp()
            try? FileManager.default.removeItem(at: log)
        }
    }

    func start(command: String) async throws -> Setup {
        let log = FileManager.default.temporaryDirectory.appending(path: "mode-model-\(UUID().uuidString).log")
        let (model, port) = try await RealClaudePermissionTests().startModel(log: log, command: command)
        let harness = try await RealClaudeAPIErrorTests().makeHarness(stubURL: "http://127.0.0.1:\(port)")
        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.gitProvider = { harness.repo.git }
        try await driver.ensureServer()
        return Setup(harness: harness, model: model, log: log)
    }

    func spawn(_ setup: Setup, mode: PermissionMode) async throws -> AgentSession {
        try #require(try await setup.harness.runtime.spawn(
            in: setup.harness.project, kind: .builder, count: 1, git: setup.harness.repo.git, task: "Run the command", permissionMode: mode
        ).first)
    }

    @Test(.timeLimit(.minutes(3)), arguments: PermissionMode.allCases)
    func gitPushIsDeniedEvenUnderBypass(mode: PermissionMode) async throws {
        let setup = try await start(command: "git push origin HEAD")
        defer { setup.cleanUp() }

        let session = try await spawn(setup, mode: mode)
        try await waitUntil(timeout: .seconds(90)) { setup.requests().contains("toolu_first") && session.agent.status == .idle }

        let requests = setup.requests()
        #expect(requests.contains(mode.isSupervised ? "Developer agents may never push" : "Saturn never lets agents run"), "\(mode)")
        #expect(!requests.contains("src refspec") && !requests.contains("No configured push destination"), "\(mode)")
        #expect(try setup.harness.database.openChatRequests(projectId: try #require(setup.harness.project.id)).isEmpty)
        #expect(session.transcript.session?.sessionID != nil)
    }

    @Test(.timeLimit(.minutes(3))) func fullAccessRunsEverydayWorktreeCommandsWithoutAnyRequest() async throws {
        let setup = try await start(command: "mkdir -p build && touch build/x && rm -rf build && chmod +x README.md && mv README.md README.txt && printf saturn-%s ran")
        defer { setup.cleanUp() }

        let session = try await spawn(setup, mode: .fullAccess)
        try await waitUntil(timeout: .seconds(90)) { setup.requests().contains("toolu_first") && session.agent.status == .idle }

        let result = try #require(setup.requests().components(separatedBy: "toolu_first").last)
        #expect(result.contains("saturn-ran"))
        #expect(try setup.harness.database.openChatRequests(projectId: try #require(setup.harness.project.id)).isEmpty)
        #expect(!(session.transcript.entries.contains { if case .notice(.permissionModeLowered, _) = $0.content { true } else { false } }))
    }

    @Test(.timeLimit(.minutes(3))) func autoAcceptEditsHoldsClaudesAskUntilTheUserAllowsIt() async throws {
        let setup = try await start(command: "curl --version")
        defer { setup.cleanUp() }

        let session = try await spawn(setup, mode: .autoAcceptEdits)
        try await waitUntil(timeout: .seconds(90)) { setup.requests().contains("toolu_first") && session.agent.status == .idle }
        let projectId = try #require(setup.harness.project.id)
        let items = try setup.harness.database.openChatRequests(projectId: projectId).filter { $0.kind == .permission }
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.title.contains("curl --version"))
        #expect(setup.requests().contains("so Saturn asked them in the chat"))

        try setup.harness.runtime.answerPermission(requestId: try #require(item.id), allow: true)
        try await waitUntil(timeout: .seconds(90)) { setup.requests().contains("toolu_second") && session.agent.status == .idle }

        let second = try #require(setup.requests().components(separatedBy: "toolu_second").last)
        #expect(second.contains("curl "))
        #expect(!second.contains("asked them in the chat"))
        #expect(try setup.harness.database.openChatRequests(projectId: projectId).filter { $0.kind == .permission }.isEmpty)
    }

    @Test(.timeLimit(.minutes(3))) func aBypassDisabledBySettingsFallsBackToAutoWithANotice() async throws {
        let setup = try await start(command: "printf saturn-%s ran")
        defer { setup.cleanUp() }
        let settings = setup.harness.repo.root.appending(path: ".claude/settings.json")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"permissions":{"disableBypassPermissionsMode":"disable"}}"#.write(to: settings, atomically: true, encoding: .utf8)
        try await setup.harness.repo.git.run(["add", ".claude/settings.json"], in: setup.harness.repo.root)
        try await setup.harness.repo.git.run(["commit", "-m", "Disable bypass"], in: setup.harness.repo.root)

        let session = try await spawn(setup, mode: .fullAccess)
        try await waitUntil(timeout: .seconds(120)) { setup.requests().contains("toolu_first") && session.agent.status == .idle }

        let notices = session.transcript.entries.compactMap { entry -> String? in
            if case .notice(.permissionModeLowered, let detail) = entry.content { return detail }
            return nil
        }
        #expect(notices == ["Running in Auto mode: Claude Code refused Full access (it started in default mode instead)."])
        #expect(try setup.harness.runtime.turnSetup(for: session.agent).mode == .auto)
        #expect(setup.requests().components(separatedBy: "toolu_first").last?.contains("saturn-ran") == true)
    }
}
