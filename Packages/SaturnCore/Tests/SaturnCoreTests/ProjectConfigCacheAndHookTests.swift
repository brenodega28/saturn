import Foundation
import Synchronization
import Testing
@testable import SaturnCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@Suite struct ProjectConfigCacheAndHookTests {
    private func makeTempDir(_ prefix: String = "saturn-cache") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func overwriteInPlace(_ url: URL, text: String) throws {
        let fd = url.path.withCString { open($0, O_WRONLY | O_TRUNC) }
        #expect(fd >= 0)
        defer { close(fd) }
        let bytes = Array(text.utf8)
        let written = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        #expect(written == bytes.count)
    }

    private func inode(of url: URL) -> UInt64? {
        var info = stat()
        guard url.path.withCString({ stat($0, &info) }) == 0 else { return nil }
        return UInt64(info.st_ino)
    }

    @Test func rapidSameSecondInPlaceSameSizeAndDifferentSizeEditsBustCache() throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try ProjectSetupPlan().apply(to: repo)

        let prefsFile = ProjectPreferences.file(in: repo)
        let first = "branch_prefix: aaa\n"
        let sameSize = "branch_prefix: bbb\n"
        let diffSize = "branch_prefix: longer-prefix\n"
        #expect(first.utf8.count == sameSize.utf8.count)

        try first.write(to: prefsFile, atomically: true, encoding: .utf8)
        let ino1 = try #require(inode(of: prefsFile))
        #expect(ProjectConfigLoader.load(repository: repo).preferences.branchPrefix == "aaa")
        // Second load hits cache
        #expect(ProjectConfigLoader.load(repository: repo).preferences.branchPrefix == "aaa")

        // Rapid same-second IN-PLACE overwrite with IDENTICAL size and IDENTICAL inode
        try overwriteInPlace(prefsFile, text: sameSize)
        #expect(inode(of: prefsFile) == ino1)
        #expect(ProjectConfigLoader.load(repository: repo).preferences.branchPrefix == "bbb")

        // Rapid same-second different-size edit
        try overwriteInPlace(prefsFile, text: diffSize)
        #expect(ProjectConfigLoader.load(repository: repo).preferences.branchPrefix == "longer-prefix")
    }

    @Test func atomicRenameReplacementAndDeletionBustCache() throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try ProjectSetupPlan().apply(to: repo)

        let checksFile = ChecksConfig.file(in: repo)
        try "checks:\n  - name: a1\n    kind: test\n    command: echo 1\n".write(to: checksFile, atomically: true, encoding: .utf8)
        #expect(ProjectConfigLoader.load(repository: repo).checks?.checks.map(\.name) == ["a1"])

        // Atomic rename replacement with identical byte count
        let staging = ProjectConfig.directory(in: repo).appending(path: "checks.yaml.tmp")
        try "checks:\n  - name: b2\n    kind: test\n    command: echo 2\n".write(to: staging, atomically: false, encoding: .utf8)
        #expect(rename(staging.path, checksFile.path) == 0)
        #expect(ProjectConfigLoader.load(repository: repo).checks?.checks.map(\.name) == ["b2"])

        // File deletion
        try FileManager.default.removeItem(at: checksFile)
        #expect(ProjectConfigLoader.load(repository: repo).checks == nil)
    }

    @Test func agentProfileAddInPlaceEditRenameAndDeleteBustCache() throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try ProjectSetupPlan().apply(to: repo)

        #expect(ProjectConfigLoader.load(repository: repo).agents.isEmpty)

        let agentsDir = ProjectConfig.directory(in: repo).appending(path: AgentProfile.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)
        let profileFile = agentsDir.appending(path: "swift-builder.yaml")
        try "name: Alpha\nkind: builder\n".write(to: profileFile, atomically: true, encoding: .utf8)

        let afterAdd = ProjectConfigLoader.load(repository: repo)
        #expect(afterAdd.agents.map(\.id) == ["swift-builder"])
        #expect(afterAdd.agents.map(\.name) == ["Alpha"])

        // Same-size in-place edit inside .saturn/agents/ (does NOT update directory mtime!)
        try overwriteInPlace(profileFile, text: "name: Bravo\nkind: builder\n")
        #expect(ProjectConfigLoader.load(repository: repo).agents.map(\.name) == ["Bravo"])

        // Rename agent file
        let renamedFile = agentsDir.appending(path: "rust-builder.yaml")
        try FileManager.default.moveItem(at: profileFile, to: renamedFile)
        #expect(ProjectConfigLoader.load(repository: repo).agents.map(\.id) == ["rust-builder"])

        // Delete agent file
        try FileManager.default.removeItem(at: renamedFile)
        #expect(ProjectConfigLoader.load(repository: repo).agents.isEmpty)
    }

    @Test func missingSaturnDirectoryCreatedLaterAndDeletedLater() throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }

        // Missing .saturn/
        let initial = ProjectConfigLoader.load(repository: repo)
        #expect(initial.checks == nil && initial.agents.isEmpty && initial.issues.isEmpty)
        // Cached hit on missing .saturn/
        #expect(ProjectConfigLoader.load(repository: repo) == initial)

        // Create .saturn/ later
        try ProjectConfigLoader.write(
            ChecksConfig(checks: [CheckDefinition(name: "unit", kind: .test, command: "swift test")]),
            repository: repo
        )
        #expect(ProjectConfigLoader.load(repository: repo).checks?.checks.map(\.name) == ["unit"])

        // Delete .saturn/ completely
        try FileManager.default.removeItem(at: ProjectConfig.directory(in: repo))
        #expect(ProjectConfigLoader.load(repository: repo).checks == nil)
    }

    @Test func symlinkedReposRetargetingAndCrossPathInvalidation() throws {
        let container = try makeTempDir("saturn-sym")
        defer { try? FileManager.default.removeItem(at: container) }

        let repo1 = container.appending(path: "repo1", directoryHint: .isDirectory)
        let repo2 = container.appending(path: "repo2", directoryHint: .isDirectory)
        let link = container.appending(path: "link", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo2, withIntermediateDirectories: true)
        try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "one"), repository: repo1)
        try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "two"), repository: repo2)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo1)

        #expect(ProjectConfigLoader.load(repository: link).preferences.branchPrefix == "one")
        #expect(ProjectConfigLoader.load(repository: repo1).preferences.branchPrefix == "one")

        // Write via symlink, read via real path
        try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "one-updated"), repository: link)
        #expect(ProjectConfigLoader.load(repository: repo1).preferences.branchPrefix == "one-updated")
        #expect(ProjectConfigLoader.load(repository: link).preferences.branchPrefix == "one-updated")

        // Retarget symlink from repo1 to repo2
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo2)
        #expect(ProjectConfigLoader.load(repository: link).preferences.branchPrefix == "two")
    }

    @Test func migrationNoticesAreNotCachedAcrossSubsequentLoads() throws {
        let repo = try makeTempDir("saturn-mig")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: repo), withIntermediateDirectories: true)

        var unversioned = PermissionsConfig(version: nil)
        let idx = try #require(unversioned.profiles.firstIndex { $0.id == "commander" })
        unversioned.profiles[idx].levels = PushPermissionMigration.savedCommanderLevels
        try ProjectConfigLoader.write(unversioned, repository: repo)

        let first = ProjectConfigLoader.load(repository: repo)
        #expect(first.migrationNotices.count == 1)
        #expect(first.permissions.resolve(for: .commander).level(.gitPush) == .ask)

        // Second load must NOT repeat migration notices
        let second = ProjectConfigLoader.load(repository: repo)
        #expect(second.migrationNotices.isEmpty)
        #expect(second.permissions.resolve(for: .commander).level(.gitPush) == .ask)

        // Creating .saturn/roles/ later MUST bust cache and trigger role migration
        let rolesDir = RoleMigration.rolesDirectory(in: repo)
        try FileManager.default.createDirectory(at: rolesDir, withIntermediateDirectories: true)
        let third = ProjectConfigLoader.load(repository: repo)
        #expect(!third.migrationNotices.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: rolesDir.path))
        #expect(ProjectConfigLoader.load(repository: repo).migrationNotices.isEmpty)
    }

    @Test func concurrentLoadsAndWritesStayThreadSafeAndConsistent() async throws {
        let repo = try makeTempDir("saturn-conc")
        defer { try? FileManager.default.removeItem(at: repo) }
        try ProjectSetupPlan().apply(to: repo)
        try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "init"), repository: repo)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    for _ in 0..<40 {
                        let cfg = ProjectConfigLoader.load(repository: repo)
                        #expect(cfg.issues.isEmpty)
                        #expect(!cfg.preferences.branchPrefix.isEmpty)
                    }
                }
            }
            group.addTask {
                for i in 1...15 {
                    try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "rev-\(i)"), repository: repo)
                }
            }
            try await group.waitForAll()
        }

        #expect(ProjectConfigLoader.load(repository: repo).preferences.branchPrefix == "rev-15")
    }

    @Test func boundedCacheEvictsCleanlyAcrossMoreThan64Repositories() throws {
        var repos: [URL] = []
        defer { for r in repos { try? FileManager.default.removeItem(at: r) } }

        for i in 0..<70 {
            let repo = try makeTempDir("saturn-lru-\(i)")
            repos.append(repo)
            try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "p-\(i)"), repository: repo)
            #expect(ProjectConfigLoader.load(repository: repo).preferences.branchPrefix == "p-\(i)")
        }
        // Reload first (evicted) repo and verify it still loads accurately
        #expect(ProjectConfigLoader.load(repository: repos[0]).preferences.branchPrefix == "p-0")
    }

    @Test func worktreePathLoadsAndCachesIndependentlyOfMainRepo() async throws {
        let testRepo = try await TestRepository.make()
        defer { testRepo.delete() }
        try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "main-prefix"), repository: testRepo.root)

        let wtURL = testRepo.root.appending(path: ".crew/wt-cache-test", directoryHint: .isDirectory)
        try await testRepo.git.run(["worktree", "add", wtURL.path, "-b", "crew/wt-cache-test"], in: testRepo.root)
        try ProjectConfigLoader.write(ProjectPreferences(branchPrefix: "wt-prefix"), repository: wtURL)

        #expect(ProjectConfigLoader.load(repository: testRepo.root).preferences.branchPrefix == "main-prefix")
        #expect(ProjectConfigLoader.load(repository: wtURL).preferences.branchPrefix == "wt-prefix")
    }

    @Test @MainActor func asyncWriteGuardDoesNotBlockMainActorWhileGitRuns() async throws {
        let repo = try makeTempDir("saturn-async-wg")
        defer { try? FileManager.default.removeItem(at: repo) }
        let repoPath = realPath(of: repo)

        let (startedStream, startedCont) = AsyncStream<Void>.makeStream()
        let (releaseStream, releaseCont) = AsyncStream<Void>.makeStream()

        let slowGit = GitRunner(
            run: { _, _, _ in "build/out.log\0" },
            runAsync: { _, _, _ in
                startedCont.yield()
                startedCont.finish()
                for await _ in releaseStream { break }
                return "build/out.log\0"
            }
        )

        let policy = PermissionsConfig().policy(for: .pilot, readOnly: true, repository: repoPath)
        let assessTask = Task { @MainActor in
            await policy.assessAsync(
                tool: "Bash",
                input: .object(["command": .string("echo hi > build/out.log")]),
                directory: repoPath,
                git: slowGit
            )
        }

        // Wait until git is actively in-flight; if assessAsync blocked @MainActor, this would deadlock.
        for await _ in startedStream { break }

        // Execute directly on @MainActor while git is still suspended in-flight.
        var mainActorRanWhileGitInFlight = false
        await MainActor.run { mainActorRanWhileGitInFlight = true }
        #expect(mainActorRanWhileGitInFlight)

        // Release git and verify assessment completes cleanly.
        releaseCont.yield()
        releaseCont.finish()
        let assessment = await assessTask.value
        #expect(assessment?.needs.allSatisfy { $0.capability == .runShell } == true)
    }

    @Test func sourceGuardSkipsGitForReadOnlyNestedAndEscapingPaths() async throws {
        let testRepo = try await TestRepository.make()
        defer { testRepo.delete() }
        let root = realPath(of: testRepo.root)
        try "build/\n".write(to: testRepo.root.appending(path: ".gitignore"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(atPath: root + "/nested/.git", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root + "/build", withIntermediateDirectories: true)

        let calls = Mutex(0)
        let counting = GitRunner(
            run: { args, input, dir in
                calls.withLock { $0 += 1 }
                return GitRunner.live.run(args, input, dir)
            },
            runAsync: { args, input, dir in
                calls.withLock { $0 += 1 }
                return await GitRunner.live.runAsync(args, input, dir)
            }
        )
        let guardMode = WriteGuard.sourceFiles(repo: root)

        // Read-only commands: 0 git calls
        _ = await ShellRisk.needsAsync(ofLine: "swift test && git status", guard: guardMode, directory: root, git: counting)
        #expect(calls.withLock { $0 } == 0)

        // Nested checkout write: 0 git calls and still flagged risky
        let nested = await ShellRisk.needsAsync(ofLine: "echo x > nested/a.swift", guard: guardMode, directory: root, git: counting)
        #expect(nested.contains { $0.capability == .riskyCommands })
        #expect(calls.withLock { $0 } == 0)

        // Ignored path write: exactly 1 git call and allowed
        let ignored = await ShellRisk.needsAsync(ofLine: "echo x > build/a.log && touch build/b.log", guard: guardMode, directory: root, git: counting)
        #expect(ignored.allSatisfy { $0.capability == .runShell })
        #expect(calls.withLock { $0 } == 1)
    }

    @Test @MainActor func sudoGitPushStillDeniedWithSinglePassHook() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try harness.supervise()
        let projectId = try #require(harness.project.id)
        let now = Date()
        let builder = try harness.database.insert(Agent(
            projectId: projectId, role: AgentKind.builder.rawValue, name: "Builder",
            worktreePath: harness.repo.root.path, status: .idle, model: AgentKind.builder.defaultModel,
            task: "Test", readOnly: false, permissionMode: .supervised, createdAt: now, updatedAt: now
        ))

        let input = JSONValue.object([
            "hook_event_name": .string("PreToolUse"),
            "tool_name": .string("Bash"),
            "tool_input": .object(["command": .string("sudo git push origin main")]),
        ])
        let reply = await harness.runtime.handleHook(input, agentID: try #require(builder.id))
        #expect(reply["hookSpecificOutput"]?["permissionDecision"]?.string == "deny")
        #expect(reply["hookSpecificOutput"]?["permissionDecisionReason"]?.string == AgentRuntime.neverPushReason)
    }
}
