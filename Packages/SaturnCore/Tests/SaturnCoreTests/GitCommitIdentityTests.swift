import Foundation
import GRDB
import Testing
@testable import SaturnCore

enum ConfiguredIdentity: CaseIterable {
    case none, full, nameOnly, emailOnly, blankName

    static let saturn = "Saturn <saturn@localhost>"
    static let user = "Ada <ada@example.test>"

    var userOrSaturn: String { self == .full ? Self.user : Self.saturn }

    private var userSection: String {
        switch self {
        case .none: ""
        case .full: "name = Ada\nemail = ada@example.test\n"
        case .nameOnly: "name = Ada\n"
        case .emailOnly: "email = ada@example.test\n"
        case .blankName: "name = \"  \"\nemail = ada@example.test\n"
        }
    }

    func write(to config: URL) throws {
        try "[user]\nuseConfigOnly = true\n\(userSection)".write(to: config, atomically: true, encoding: .utf8)
    }

    static func environment(config: URL) -> [String: String] {
        var environment = ToolLocator().environment().filter { !$0.key.hasPrefix("GIT_") && $0.key != "EMAIL" }
        environment["GIT_CONFIG_GLOBAL"] = config.path
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        return environment
    }

    func git(in directory: URL) throws -> GitClient {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let config = directory.appending(path: "gitconfig-\(UUID().uuidString)")
        try write(to: config)
        let executable = try #require(ToolLocator().locate("git"))
        return GitClient(executable: executable, runner: CommandRunner(environment: Self.environment(config: config)))
    }
}

private struct ConfigUnavailable: Error {}

private extension GitClient {
    func authorAndCommitter(of ref: String = "HEAD", in directory: URL) async throws -> [String] {
        try await run(["log", "-1", "--format=%an <%ae>%n%cn <%ce>", ref], in: directory).split(separator: "\n").map(String.init)
    }

    func signedLog(_ arguments: [String], in directory: URL) async throws -> [String] {
        try await run(["log", "--first-parent", "--format=%s | %an <%ae> | %cn <%ce>"] + arguments, in: directory).split(separator: "\n").map(String.init)
    }

    var withUnreadableConfig: GitClient {
        GitClient(executor: { arguments, directory in
            if arguments.first == "config" { throw ConfigUnavailable() }
            return try await execute(arguments, in: directory.map { URL(fileURLWithPath: $0, isDirectory: true) })
        }, fileSystem: fileSystem)
    }
}

@MainActor
@Suite(.serialized) struct GitCommitIdentityTests {
    static let saturnTwice = [ConfiguredIdentity.saturn, ConfiguredIdentity.saturn]

    func bySaturn(_ subjects: String...) -> [String] {
        subjects.map { "\($0) | \(ConfiguredIdentity.saturn) | \(ConfiguredIdentity.saturn)" }
    }

    struct Crew {
        let harness: AgentHarness
        let driver: AgentRunDriver
        let git: GitClient
        let run: Run
        let worktrees: [URL]
        let branches: [String]
    }

    func makeCrew(_ configured: ConfiguredIdentity, files: [(name: String, text: String)]) async throws -> Crew {
        let harness = try await AgentHarness.make()
        let git = try configured.git(in: harness.data)
        let driver = AgentRunDriver(runtime: harness.runtime)
        driver.gitProvider = { git }
        let projectId = try #require(harness.project.id)
        let task = try harness.database.insert(Chat(projectId: projectId, title: "Greeting", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now))
        let run = try harness.database.insert(
            Run(projectId: projectId, taskId: try #require(task.id), workflow: "w", status: .waitingOnYou, startedAt: .now, title: "Greeting"), state: RunEngineState()
        )
        var worktrees: [URL] = []
        var branches: [String] = []
        for (index, file) in files.enumerated() {
            let session = try await harness.runtime.createRunAgent(
                in: harness.project, kind: .builder, name: "Dev \(index + 1)", runId: try #require(run.id), runStepId: nil,
                planTaskId: "t\(index)", task: "Greeting", git: harness.repo.git
            )
            let worktree = try #require(session.agent.worktreeURL)
            try file.text.write(to: worktree.appending(path: file.name), atomically: true, encoding: .utf8)
            try await harness.repo.git.run(["add", "-A"], in: worktree)
            try await harness.repo.git.run(["commit", "-m", "Change \(file.name)"], in: worktree)
            worktrees.append(worktree)
            branches.append(try #require(session.agent.branch))
        }
        return Crew(harness: harness, driver: driver, git: git, run: run, worktrees: worktrees, branches: branches)
    }

    func makeFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "saturn-identity-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    func moveMainOn(_ setup: RunDriverTests.MergeSetup) async throws -> String {
        try await setup.git.run(["commit", "--allow-empty", "-m", "Move main on"], in: setup.root)
        return try await setup.head("main")
    }

    func rewind(_ setup: RunDriverTests.MergeSetup, main: String, delivery: String) async throws {
        try await setup.git.run(["reset", "--hard", main], in: setup.root)
        try await setup.git.run(["branch", "--force", RunDriverTests.MergeSetup.branch, delivery], in: setup.root)
    }

    @Test(arguments: [ConfiguredIdentity.full, .nameOnly, .emailOnly, .blankName])
    func aRepositoryFromATemplateUsesYourIdentityOrSaturns(configured: ConfiguredIdentity) async throws {
        let scratch = makeFolder()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let git = try configured.git(in: scratch)
        let folder = scratch.appending(path: "shop", directoryHint: .isDirectory)

        try await CrewTemplates.createRepository(at: folder, template: nil, git: git)

        #expect(try await git.authorAndCommitter(in: folder) == [configured.userOrSaturn, configured.userOrSaturn])
    }

    @Test func aRepositoryFromATemplateIsSaturnsWhenGitConfigCannotRun() async throws {
        let scratch = makeFolder()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let git = try ConfiguredIdentity.full.git(in: scratch)
        let folder = scratch.appending(path: "shop", directoryHint: .isDirectory)

        try await CrewTemplates.createRepository(at: folder, template: nil, git: git.withUnreadableConfig)

        #expect(try await git.authorAndCommitter(in: folder) == Self.saturnTwice)
    }

    @Test func aProjectCreatedByTheHostUsesYourIdentityOrSaturns() async throws {
        let scratch = makeFolder()
        let bin = try FakeClaude.install()
        let data = DaemonTestPaths.shortDirectory()
        defer { for url in [scratch, bin, data] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let config = scratch.appending(path: "gitconfig")
        var options = DaemonHarness.hostOptions(bin: bin)
        options.processEnvironment = ConfiguredIdentity.environment(config: config)
        let host = try await SaturnHost.start(paths: AppPaths(root: data), secrets: InMemorySecretStore(), options: options)
        let git = try #require(host.git)

        for configured in [ConfiguredIdentity.full, .nameOnly] {
            try configured.write(to: config)
            let folder = scratch.appending(path: "shop-\(configured)", directoryHint: .isDirectory)
            _ = try await host.createProject(at: folder)
            #expect(try await git.authorAndCommitter(in: folder) == [configured.userOrSaturn, configured.userOrSaturn])
        }
        await host.stop()
    }

    @Test func mergingADeliveryNeedsAReadableConfigWithBothNameAndEmail() async throws {
        let setup = try await RunDriverTests().makeMergeSetup()
        defer { setup.harness.cleanUp() }
        for configured in ConfiguredIdentity.allCases {
            let arguments = try await setup.driver.commitIdentity(in: setup.root, git: configured.git(in: setup.harness.data))
            #expect(arguments == (configured == .full ? [] : ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]))
        }

        let unreadable = try ConfiguredIdentity.full.git(in: setup.harness.data).withUnreadableConfig
        setup.driver.gitProvider = { unreadable }
        let before = try await setup.head("main")
        await #expect(throws: ConfigUnavailable.self) { try await setup.driver.commitIdentity(in: setup.root, git: unreadable) }
        await #expect(throws: ConfigUnavailable.self) { _ = try await setup.driver.mergeDelivery(setup.run, method: .mergeCommit) }
        #expect(try await setup.head("main") == before)
    }

    @Test func mergingADeliveryUsesYourIdentityOrSaturns() async throws {
        let setup = try await RunDriverTests().makeMergeSetup()
        defer { setup.harness.cleanUp() }
        let start = try await moveMainOn(setup)
        let delivery = try await setup.head(RunDriverTests.MergeSetup.branch)

        for (method, configured) in [(MergeMethod.mergeCommit, ConfiguredIdentity.full), (.mergeCommit, .nameOnly), (.rebase, .nameOnly)] {
            try await rewind(setup, main: start, delivery: delivery)
            let git = try configured.git(in: setup.harness.data)
            setup.driver.gitProvider = { git }

            _ = try await setup.driver.mergeDelivery(setup.run, method: method)

            let author = method == .rebase ? "Saturn Tests <tests@saturn.invalid>" : configured.userOrSaturn
            #expect(try await git.authorAndCommitter(of: "main", in: setup.root) == [author, configured.userOrSaturn], "\(method) \(configured)")
        }
    }

    @Test func squashingOntoABaseThatMovedOnNeedsYourOwnIdentity() async throws {
        let setup = try await RunDriverTests().makeMergeSetup()
        defer { setup.harness.cleanUp() }
        let start = try await setup.head("main")
        let delivery = try await setup.head(RunDriverTests.MergeSetup.branch)
        let nameOnly = try ConfiguredIdentity.nameOnly.git(in: setup.harness.data)
        setup.driver.gitProvider = { nameOnly }

        _ = try await setup.driver.mergeDelivery(setup.run, method: .squash)
        #expect(try await nameOnly.authorAndCommitter(of: "main", in: setup.root) == Self.saturnTwice)

        try await rewind(setup, main: start, delivery: delivery)
        let moved = try await moveMainOn(setup)
        await #expect(throws: RunDriverError.self) { _ = try await setup.driver.mergeDelivery(setup.run, method: .squash) }

        let full = try ConfiguredIdentity.full.git(in: setup.harness.data)
        setup.driver.gitProvider = { full }
        _ = try await setup.driver.mergeDelivery(setup.run, method: .squash)
        #expect(try await full.authorAndCommitter(of: "main", in: setup.root) == [ConfiguredIdentity.user, ConfiguredIdentity.user])
        #expect(try await setup.head("main^1") == moved)
    }

    @Test func theMergeQueueAlwaysCommitsAsSaturn() async throws {
        let fixture = try await MergeQueueTests().makeFixture()
        defer { fixture.harness.cleanUp() }
        let git = try ConfiguredIdentity.full.git(in: fixture.harness.data)
        fixture.driver.gitProvider = { git }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])

        await fixture.drain()

        #expect(try fixture.state(of: alpha) == .merged)
        #expect(try await git.authorAndCommitter(of: "main", in: fixture.root) == Self.saturnTwice)
    }

    @Test func takingAQueueConflictAlwaysCommitsAsSaturn() async throws {
        let fixture = try await MergeQueueTests().makeFixture()
        defer { fixture.harness.cleanUp() }
        let git = try ConfiguredIdentity.full.git(in: fixture.harness.data)
        fixture.driver.gitProvider = { git }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        try await fixture.git.run(["commit", "--allow-empty", "-m", "Move main on"], in: fixture.root)
        try await fixture.harness.database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = 'conflict' WHERE runId = ?", arguments: [alpha.id!])
        }

        let checkout = try await fixture.queue.takeConflict(taskId: alpha.taskId)

        #expect(checkout.files.isEmpty)
        #expect(try await git.run(["rev-parse", "HEAD^2"], in: checkout.path) == git.run(["rev-parse", "main"], in: checkout.path))
        #expect(try await git.authorAndCommitter(in: checkout.path) == Self.saturnTwice)
    }

    @Test func combiningBuilderBranchesAlwaysCommitsAsSaturn() async throws {
        let crew = try await makeCrew(.full, files: [("a.txt", "a\n"), ("b.txt", "b\n")])
        defer { crew.harness.cleanUp() }
        let root = crew.harness.repo.root

        #expect(try await crew.driver.firstConflict(for: crew.run, project: crew.harness.project, git: crew.git) == nil)
        let commits = try await crew.git.run(["cat-file", "--batch-all-objects", "--batch-check=%(objecttype) %(objectname)"], in: root)
            .split(separator: "\n").filter { $0.hasPrefix("commit ") }.map { String($0.dropFirst("commit ".count)) }
        let trialMerges = try await crew.git.signedLog(["--no-walk"] + commits, in: root).filter { $0.hasPrefix("Saturn trial merge") }
        #expect(trialMerges == bySaturn("Saturn trial merge", "Saturn trial merge"))

        let result = try await crew.driver.prepareIntegrationWorktree(for: crew.run, project: crew.harness.project, git: crew.git, purpose: "delivery")
        guard case .ready(let worktree, _) = result else { Issue.record("The branches conflicted"); return }
        #expect(try await crew.git.signedLog(["-2"], in: worktree) == bySaturn("Merge \(crew.branches[1])", "Merge \(crew.branches[0])"))

        let builder = crew.worktrees[0]
        try "unfinished\n".write(to: builder.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        let conflict = AgentRunDriver.BranchConflict(branch: crew.branches[0], base: "main", mergedBefore: [crew.branches[1]], files: ["a.txt"])
        _ = try await crew.driver.stageConflict(conflict, in: builder, git: crew.git)
        let staged = try await crew.git.signedLog(["-2"], in: builder)
        #expect(staged.first?.hasPrefix("Merge branch '\(crew.branches[1])'") == true)
        #expect(staged.first?.hasSuffix(" | \(ConfiguredIdentity.saturn) | \(ConfiguredIdentity.saturn)") == true)
        #expect(staged.last == bySaturn("Work in progress before merging the other branches").first)
    }

    @Test func resolvingAConflictBetweenBuildersAlwaysCommitsAsSaturn() async throws {
        let crew = try await makeCrew(.full, files: [("README.md", "from A\n"), ("README.md", "from B\n")])
        defer { crew.harness.cleanUp() }
        let loser = crew.worktrees[1]
        try "unfinished\n".write(to: loser.appending(path: "README.md"), atomically: true, encoding: .utf8)
        let conflict = MergeConflict(branch: crew.branches[0], other: crew.branches[1], otherIsBase: false, paths: ["README.md"])

        try await crew.driver.keep(crew.branches[0], resolving: conflict, in: crew.run)

        #expect(try await crew.git.signedLog(["-2"], in: loser)
            == bySaturn("Keep \(crew.branches[0])’s version of README.md", "Work in progress before resolving a conflict"))

        try await crew.harness.repo.git.run(["reset", "--hard", "HEAD~2"], in: loser)
        let unset = try ConfiguredIdentity.none.git(in: crew.harness.data)
        crew.driver.gitProvider = { unset }
        let staged = try await crew.driver.stageForMergeTool(conflict, in: crew.run)
        #expect(staged.files == ["README.md"])
        #expect(try await unset.execute(["rev-parse", "--verify", "MERGE_HEAD"], in: staged.worktree).succeeded)
    }

    @Test func resolvingAConflictWithTheBaseAlwaysCommitsAsSaturn() async throws {
        let crew = try await makeCrew(.full, files: [("README.md", "from A\n")])
        defer { crew.harness.cleanUp() }
        let root = crew.harness.repo.root
        let builder = crew.worktrees[0]
        try "from main\n".write(to: root.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try await crew.harness.repo.git.run(["commit", "-am", "Move main on"], in: root)
        let start = try await crew.git.run(["rev-parse", "HEAD"], in: builder).trimmed
        let conflict = MergeConflict(branch: crew.branches[0], other: "main", otherIsBase: true, paths: ["README.md"])

        for (winner, text) in [("main", "from main\n"), (crew.branches[0], "from A\n")] {
            try await crew.harness.repo.git.run(["reset", "--hard", start], in: builder)
            try await crew.driver.keep(winner, resolving: conflict, in: crew.run)
            #expect(try String(contentsOf: builder.appending(path: "README.md"), encoding: .utf8) == text)
            #expect(try await crew.git.authorAndCommitter(in: builder) == Self.saturnTwice, "\(winner)")
        }
    }

    @Test func aSpecIsAlwaysCommittedAsSaturn() async throws {
        let crew = try await makeCrew(.full, files: [])
        defer { crew.harness.cleanUp() }
        let runId = try #require(crew.run.id)
        let store = crew.driver.specStore
        let branch = RunSpecLink.branch(runId: runId)
        try store.write(SpecDocument(title: "Greeting"), to: store.draftURL(projectId: crew.run.projectId, taskId: crew.run.taskId))
        try store.save(RunSpecLink(projectId: crew.run.projectId, taskId: crew.run.taskId, path: "spec/greeting.md", branch: branch), runId: runId)

        #expect(try await crew.driver.ensureSpecBranch(for: crew.run, project: crew.harness.project, git: crew.git) == branch)

        #expect(try await crew.git.signedLog(["-1", branch], in: crew.harness.repo.root) == bySaturn("Add spec: Greeting"))
    }
}
