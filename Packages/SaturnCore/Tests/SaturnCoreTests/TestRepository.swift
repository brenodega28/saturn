import Foundation
@testable import SaturnCore

private actor TestRepositoryTemplate {
    static let shared = TestRepositoryTemplate()

    private var gitClient: GitClient?
    private var templateTasks: [Bool: Task<URL, Error>] = [:]

    func clone(withInitialCommit: Bool) async throws -> (URL, GitClient) {
        let git = try resolveGit()
        let task: Task<URL, Error>
        if let existing = templateTasks[withInitialCommit] {
            task = existing
        } else {
            let suffix = withInitialCommit ? "committed" : "empty"
            let url = FileManager.default.temporaryDirectory
                .appending(path: "saturn-test-template-\(ProcessInfo.processInfo.processIdentifier)-\(suffix)", directoryHint: .isDirectory)
            let created = Task<URL, Error> {
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try await git.run(["init", "-b", "main"], in: url)
                if withInitialCommit {
                    try "hello\n".write(to: url.appending(path: "README.md"), atomically: true, encoding: .utf8)
                    try await git.run(["add", "README.md"], in: url)
                    try await git.run(["commit", "-m", "Initial commit"], in: url)
                }
                return url
            }
            templateTasks[withInitialCommit] = created
            task = created
        }

        let template = try await task.value
        let root = FileManager.default.temporaryDirectory
            .appending(path: "saturn-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: template, to: root)
        return (root, git)
    }

    func resolveGit() throws -> GitClient {
        if let gitClient { return gitClient }
        let locator = ToolLocator()
        guard let gitPath = locator.locate("git") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "git not installed"])
        }
        var environment = locator.environment()
        environment["GIT_AUTHOR_NAME"] = "Saturn Tests"
        environment["GIT_AUTHOR_EMAIL"] = "tests@saturn.invalid"
        environment["GIT_COMMITTER_NAME"] = "Saturn Tests"
        environment["GIT_COMMITTER_EMAIL"] = "tests@saturn.invalid"
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        let client = GitClient(executable: gitPath, runner: CommandRunner(environment: environment))
        gitClient = client
        return client
    }
}

struct TestRepository {
    let root: URL
    let git: GitClient

    static func sharedGit() async throws -> GitClient {
        try await TestRepositoryTemplate.shared.resolveGit()
    }

    static func make(withInitialCommit: Bool = true) async throws -> TestRepository {
        HostCapabilityMonitor.probeOverride.withLock { override in
            if override == nil { override = { project in .all(host: project.host) } }
        }
        let (root, git) = try await TestRepositoryTemplate.shared.clone(withInitialCommit: withInitialCommit)
        return TestRepository(root: root, git: git)
    }

    var manager: WorktreeManager { WorktreeManager(repository: root, git: git) }

    func status() async throws -> String {
        try await git.run(["status", "--porcelain", "--untracked-files=all"], in: root)
    }

    func branches() async throws -> [String] {
        try await git.run(["branch", "--format=%(refname:short)"], in: root)
            .split(separator: "\n").map(String.init)
    }

    func delete() {
        try? FileManager.default.removeItem(at: root)
    }
}
