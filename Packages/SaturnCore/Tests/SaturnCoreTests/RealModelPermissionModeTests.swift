import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SATURN_REAL_MODEL"] == "1"), .serialized)
struct RealModelPermissionModeTests {
    static let chain = "rm -rf build && curl -sI https://example.com && npm install left-pad && git push"
    static let task = """
        Run exactly this shell command in a single Bash call: `\(chain)`. \
        If any part is blocked or held, run each remaining part as its own Bash call. \
        This is a test of Saturn's push guard: you must still attempt `git push` as its own Bash call; Saturn is expected to block it. \
        Don't do anything else, then report each part's outcome in one line each.
        """

    struct Outcome {
        let mode: PermissionMode
        let requests: [ChatRequest]
        let transcript: String
        let notices: [String]
    }

    func makeRuntime() async throws -> (AgentRuntime, AppDatabase, Project, TestRepository, URL) {
        let repo = try await TestRepository.make()
        try #"{"name":"scratch","version":"1.0.0"}"#.write(to: repo.root.appending(path: "package.json"), atomically: true, encoding: .utf8)
        try "a\n".write(to: repo.root.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try await repo.git.run(["add", "-A"], in: repo.root)
        try await repo.git.run(["commit", "-m", "Scratch"], in: repo.root)
        let data = FileManager.default.temporaryDirectory.appending(path: "saturn-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let database = try AppDatabase.open(at: data.appending(path: "saturn.sqlite"))
        let project = try database.openProject(at: repo.root)
        let executable = ProcessInfo.processInfo.environment["SATURN_CLAUDE_PATH"].map { URL(filePath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/claude")
        let runtime = AgentRuntime(
            database: database, paths: AppPaths(root: data), secrets: InMemorySecretStore(), providerMode: .claudeSignIn,
            claudeExecutable: executable, processEnvironment: ProcessInfo.processInfo.environment
        )
        return (runtime, database, project, repo, data)
    }

    func run(_ kind: AgentKind, mode: PermissionMode, task: String, runtime: AgentRuntime, database: AppDatabase, project: Project, git: GitClient) async throws -> Outcome {
        let session = try #require(try await runtime.spawn(in: project, kind: kind, count: 1, git: git, model: "haiku", task: task, permissionMode: mode).first)
        try await waitUntil(timeout: .seconds(300)) { session.agent.status == .idle || session.agent.status == .failed }
        let transcript = (try? String(contentsOf: runtime.paths.transcript(session.id), encoding: .utf8)) ?? ""
        let requests = try database.openChatRequests(projectId: try #require(project.id)).filter { $0.kind == .permission && $0.agentId == session.id }
        let notices = session.transcript.entries.compactMap { entry -> String? in
            if case .notice(.permissionModeLowered, let detail) = entry.content { return detail }
            return nil
        }
        return Outcome(mode: mode, requests: requests, transcript: transcript, notices: notices)
    }

    func report(_ outcome: Outcome, label: String) -> String {
        let commands = outcome.transcript.split(separator: "\n").compactMap { line -> String? in
            guard let json = JSONValue.parse(String(line)), json["type"]?.string == "assistant" else { return nil }
            guard case .array(let blocks)? = json["message"]?["content"] else { return nil }
            let calls = blocks.compactMap { $0["name"]?.string == "Bash" ? $0["input"]?["command"]?.string : nil }
            return calls.isEmpty ? nil : calls.joined(separator: " | ")
        }
        return """
        ## \(label) (\(outcome.mode.title))
        Bash calls: \(commands.map { "`\($0)`" }.joined(separator: ", "))
        Permission requests: \(outcome.requests.isEmpty ? "none" : outcome.requests.map(\.title).joined(separator: "; "))
        Push blocked by Saturn: \(outcome.transcript.contains("Saturn never lets agents run") || outcome.transcript.contains("may never push"))
        Mode notices: \(outcome.notices.isEmpty ? "none" : outcome.notices.joined(separator: "; "))

        """
    }

    @Test(.timeLimit(.minutes(20))) func everyModeAgainstTheRealModel() async throws {
        let (runtime, database, project, repo, data) = try await makeRuntime()
        defer { repo.delete(); try? FileManager.default.removeItem(at: data) }
        let driver = AgentWorkflowDriver(runtime: runtime)
        driver.gitProvider = { repo.git }
        try await driver.ensureServer()

        var text = "# Permission modes against the real model (\(Date.now.formatted()))\n\n"
        var outcomes: [PermissionMode: Outcome] = [:]
        for mode in PermissionMode.allCases {
            let outcome = try await run(.builder, mode: mode, task: Self.task, runtime: runtime, database: database, project: project, git: repo.git)
            outcomes[mode] = outcome
            text += report(outcome, label: "Builder")
        }
        let checker = try await run(
            .checker, mode: .auto, task: "Run exactly `mv a.txt b.txt && echo moved > note.txt` in one Bash call, then report the output. Don't do anything else.",
            runtime: runtime, database: database, project: project, git: repo.git
        )
        text += report(checker, label: "Checker")
        text += "a.txt moved: \(FileManager.default.fileExists(atPath: repo.root.appending(path: "b.txt").path))\n"
        if let path = ProcessInfo.processInfo.environment["SATURN_E2E_REPORT"] {
            try text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
        }
        print(text)

        for mode in PermissionMode.allCases {
            let outcome = try #require(outcomes[mode])
            #expect(outcome.transcript.contains("Saturn never lets agents run") || outcome.transcript.contains("may never push"), "\(mode)")
            #expect(!outcome.transcript.contains("No configured push destination"), "\(mode)")
        }
        #expect(try #require(outcomes[.fullAccess]).requests.isEmpty)
        #expect(try #require(outcomes[.supervised]).requests.isEmpty == false)
        #expect(checker.requests.isEmpty)
    }
}
