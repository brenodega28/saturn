import Foundation
import Testing
@testable import SaturnCore

@Suite struct EvalScratchTests {
    @Test func theScratchCloneHoldsNothingAfterTheCaseCommit() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let git = repo.git
        let commitA = try await git.run(["rev-parse", "HEAD"], in: repo.root).trimmingCharacters(in: .whitespacesAndNewlines)
        try "later\n".write(to: repo.root.appending(path: "later.txt"), atomically: true, encoding: .utf8)
        try await git.run(["add", "later.txt"], in: repo.root)
        try await git.run(["commit", "--quiet", "-m", "Later work"], in: repo.root)
        let commitB = try await git.run(["rev-parse", "HEAD"], in: repo.root).trimmingCharacters(in: .whitespacesAndNewlines)
        try await git.run(["branch", "later"], in: repo.root)
        try await git.run(["tag", "v-later"], in: repo.root)

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "saturn-eval-scratch-\(UUID().uuidString)/case-1", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let scratch = EvalScratch(git: git, directory: directory)
        try await scratch.clone(from: repo.root, at: String(commitA.prefix(10)))

        #expect(try await scratch.head() == commitA)
        #expect(try await git.run(["branch", "--show-current"], in: directory).trimmingCharacters(in: .whitespacesAndNewlines) == EvalScratch.baseBranch)
        #expect(!(try await git.execute(["rev-parse", "--verify", "--quiet", "\(commitB)^{commit}"], in: directory)).succeeded)
        #expect(!(try await git.execute(["cat-file", "-e", commitB], in: directory)).succeeded)
        let log = try await git.run(["log", "--all", "--format=%H"], in: directory)
        #expect(log.split(separator: "\n").map(String.init) == [commitA])
        #expect(try await git.run(["tag"], in: directory).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(try await git.run(["remote"], in: directory).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(await !scratch.hasRemote())
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "later.txt").path))
    }
}
