import Foundation
import Synchronization
import Testing
@testable import SaturnCore

@Suite struct WorktreeRecreationTests {
    @Test func aStaleBranchWithoutAWorktreeIsRecreated() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        try await repo.git.run(["branch", "crew/qa-run-7/refunds"], in: repo.root)

        await #expect(throws: (any Error).self) {
            try await repo.manager.create(agent: "qa-run-7", slug: "refunds")
        }
        let worktree = try await repo.manager.create(agent: "qa-run-7", slug: "refunds", replacingStale: true)

        #expect(worktree.branch == "crew/qa-run-7/refunds")
        #expect(FileManager.default.fileExists(atPath: worktree.path.appending(path: "README.md").path))
    }

    @Test func aBranchCheckedOutElsewhereIsNeverReset() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let other = repo.root.appending(path: ".crew/elsewhere", directoryHint: .isDirectory)
        try await repo.git.run(["worktree", "add", "-b", "crew/qa-run-8/refunds", other.path], in: repo.root)

        await #expect(throws: (any Error).self) {
            try await repo.manager.create(agent: "qa-run-8", slug: "refunds", replacingStale: true)
        }
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func aLeftoverFolderAndAMissingWorktreeAreCleanedBeforeCreating() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let first = try await repo.manager.create(agent: "qa-run-9", slug: "refunds")
        try FileManager.default.removeItem(at: first.path)
        try FileManager.default.createDirectory(at: first.path.appending(path: "node_modules/pkg"), withIntermediateDirectories: true)
        try "x".write(to: first.path.appending(path: "node_modules/pkg/index.js"), atomically: true, encoding: .utf8)

        let worktree = try await repo.manager.create(agent: "qa-run-9", slug: "refunds", replacingStale: true)

        #expect(FileManager.default.fileExists(atPath: worktree.path.appending(path: "README.md").path))
        #expect(!FileManager.default.fileExists(atPath: worktree.path.appending(path: "node_modules").path))
        #expect(try await repo.manager.list().map(\.agent) == ["qa-run-9"])
    }

    @Test func forceRemoveStopsHoldersAndDeletesTheFolderWhenGitRefuses() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let worktree = try await repo.manager.create(agent: "qa-run-10", slug: "refunds")
        try await repo.git.run(["worktree", "lock", worktree.path.path], in: repo.root)
        let stops = Mutex(0)

        try await repo.manager.forceRemove(worktree, deleteBranch: true) { stops.withLock { $0 += 1 } }

        #expect(stops.withLock { $0 } >= 1)
        #expect(!FileManager.default.fileExists(atPath: worktree.path.path))
        #expect(try await repo.manager.list().isEmpty)
        #expect(try await repo.branches() == ["main"])
    }

    @Test func forceRemoveDeletesTheWorktreeAndItsBranch() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let worktree = try await repo.manager.create(agent: "qa-run-11", slug: "refunds")
        try "dirty".write(to: worktree.path.appending(path: "scratch.txt"), atomically: true, encoding: .utf8)

        try await repo.manager.forceRemove(worktree, deleteBranch: true)

        #expect(!FileManager.default.fileExists(atPath: worktree.path.path))
        #expect(try await repo.branches() == ["main"])
    }

    @Test func removeFolderRefusesPathsOutsideTheCrewDirectory() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        await #expect(throws: WorktreeError.outsideCrewDirectory(repo.root)) {
            try await repo.manager.removeFolder(repo.root)
        }
    }

    @Test func processesWorkingInsideAWorktreeAreStopped() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let worktree = try await repo.manager.create(agent: "qa-run-12", slug: "refunds")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["60"]
        process.currentDirectoryURL = worktree.path
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let target = realPath(of: worktree.path)
        try await waitUntil { WorktreeProcesses.processes(inside: target).contains(process.processIdentifier) }

        await WorktreeProcesses.terminate(inside: worktree.path, timeout: .seconds(2))

        try await waitUntil { !process.isRunning }
        #expect(!WorktreeProcesses.processes(inside: target).contains(getpid()))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("Timed out waiting")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
