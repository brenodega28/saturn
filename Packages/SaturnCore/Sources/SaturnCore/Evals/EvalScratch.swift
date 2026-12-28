import Foundation

extension AppPaths {
    public var evalsDirectory: URL { root.appending(path: "evals", directoryHint: .isDirectory) }

    public func evalRunDirectory(_ runID: String) -> URL {
        evalsDirectory.appending(path: runID, directoryHint: .isDirectory)
    }

    public func evalAttemptDirectory(runID: String, caseID: String, attempt: Int) -> URL {
        evalRunDirectory(runID).appending(path: "\(caseID)-\(attempt)", directoryHint: .isDirectory)
    }
}

struct EvalStop: Error {
    var failure: EvalFailure
    var detail: String?
}

struct EvalScratch {
    static let baseBranch = "main"
    let git: GitClient
    let directory: URL

    func clone(from repository: URL, at commit: String) async throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = repository.standardizedFileURL
        var sha = commit
        try await setup("find \(commit) in the repository") {
            sha = try await git.run(["rev-parse", "--verify", "--quiet", "\(commit)^{commit}"], in: source)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try await setup("create the scratch repository") {
            try await git.run(["init", "--quiet", directory.path], in: directory.deletingLastPathComponent())
        }
        try await setup("fetch \(commit)") {
            try await git.run([
                "fetch", "--quiet", "--no-tags", "--depth", "1",
                "--upload-pack", "git -c uploadpack.allowAnySHA1InWant=true upload-pack",
                source.path, sha,
            ], in: directory)
        }
        try await setup("check out \(commit)") {
            try await git.run(["checkout", "--quiet", "--detach", "FETCH_HEAD"], in: directory)
            try await git.run(["checkout", "--quiet", "-B", Self.baseBranch], in: directory)
        }
        try await setup("drop everything after \(commit)") {
            try await git.run(["reflog", "expire", "--expire=now", "--all"], in: directory)
            try await git.run(["gc", "--quiet", "--prune=now"], in: directory)
        }
        try await git.run(["config", "user.name", "Saturn Eval"], in: directory)
        try await git.run(["config", "user.email", "eval@localhost"], in: directory)
    }

    func commitPatch(_ patch: URL, message: String) async throws {
        try await setup("apply \(patch.lastPathComponent)") {
            try await git.run(["apply", "--whitespace=nowarn", patch.path], in: directory)
        }
        try await commitAll(message)
    }

    func commitModels(_ models: [String: String]) async throws {
        guard !models.isEmpty else { return }
        var preferences = ProjectPreferences.load(repository: directory)
        for (role, model) in models.sorted(by: { $0.key < $1.key }) {
            guard let kind = AgentKind(id: role.lowercased()) else {
                throw EvalStop(failure: .setupFailed, detail: "There is no \(role) role to set a model for.")
            }
            guard ModelCatalog.isValid(model) else { throw EvalStop(failure: .setupFailed, detail: "\(model) isn’t a model Saturn knows.") }
            preferences = preferences.settingModel(model, for: kind)
        }
        try ProjectConfigLoader.write(preferences, repository: directory)
        try await commitAll("Eval models")
    }

    func commitAll(_ message: String) async throws {
        try await git.run(["add", "-A"], in: directory)
        try await setup("commit \(message)") { try await git.run(["commit", "--quiet", "--allow-empty", "-m", message], in: directory) }
    }

    func head() async throws -> String {
        try await git.run(["rev-parse", "HEAD"], in: directory).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func changedFiles(since base: String) async throws -> [String] {
        try await git.run(["diff", "--name-only", base, "HEAD"], in: directory)
            .split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func hasRemote() async -> Bool {
        let remotes = try? await git.run(["remote"], in: directory)
        return !(remotes ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func applyHiddenTests(_ patch: URL) async throws {
        let result = try await git.execute(["apply", "--whitespace=nowarn", patch.path], in: directory)
        guard result.succeeded else {
            throw EvalStop(failure: .hiddenTestsFailed, detail: "The hidden tests don’t apply: \(result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    private func setup(_ step: String, _ body: () async throws -> Void) async throws {
        do { try await body() } catch let stop as EvalStop { throw stop } catch {
            throw EvalStop(failure: .setupFailed, detail: "Couldn’t \(step): \(error.localizedDescription)")
        }
    }
}

enum EvalShell {
    struct Outcome: Sendable {
        var exitCode: Int32
        var output: String
        var timedOut: Bool
    }

    static func run(_ command: String, in directory: URL, environment: [String: String], until deadline: ContinuousClock.Instant) async throws -> Outcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let output = FileManager.default.temporaryDirectory.appending(path: "saturn-eval-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        process.standardOutput = handle
        process.standardError = handle
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: output)
        }
        let finished = AsyncStream<Int32> { continuation in
            process.terminationHandler = { continuation.yield($0.terminationStatus); continuation.finish() }
        }
        try process.run()
        let watchdog = Task {
            try? await Task.sleep(until: deadline, clock: .continuous)
            if process.isRunning { process.terminate() }
        }
        let code = await withTaskCancellationHandler {
            var code: Int32 = -1
            for await status in finished { code = status }
            return code
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        watchdog.cancel()
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        return Outcome(exitCode: code, output: String(text.suffix(4000)), timedOut: ContinuousClock.now >= deadline)
    }
}
