import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct OriginStatusTests {
    @MainActor struct Fixture {
        let harness: DaemonHarness
        let projectId: Int64
        let origin: URL
        let other: URL

        var root: URL { harness.repo.root }
        var git: GitClient { harness.repo.git }

        func status() async throws -> OriginStatus {
            try await harness.host.perform(ProjectCommands.OriginStatus(projectId: projectId))
        }

        func push() async throws -> PushResult {
            try await harness.host.perform(ProjectCommands.Push(projectId: projectId))
        }

        func commit(_ message: String, in repository: URL? = nil) async throws {
            let directory = repository ?? root
            try "\(message)\n".write(to: directory.appending(path: "\(UUID().uuidString).txt"), atomically: true, encoding: .utf8)
            try await git.run(["add", "-A"], in: directory)
            try await git.run(["-c", "user.name=Tester", "-c", "user.email=tester@localhost", "commit", "-m", message], in: directory)
        }

        func commitOnOrigin(_ message: String) async throws {
            try await git.run(["pull", "--quiet", "--ff-only"], in: other)
            try await commit(message, in: other)
            try await git.run(["push", "--quiet", "origin", "main"], in: other)
        }

        func advanceClock(by seconds: TimeInterval) {
            let later = Date.now.addingTimeInterval(seconds)
            harness.host.originFetches.now = { later }
        }

        func cleanUp() async {
            await harness.cleanUp()
            try? FileManager.default.removeItem(at: origin.deletingLastPathComponent())
        }
    }

    func makeFixture(withOrigin: Bool = true) async throws -> Fixture {
        let harness = try await DaemonHarness.make()
        let scratch = DaemonTestPaths.shortDirectory("eo")
        let origin = scratch.appending(path: "origin.git", directoryHint: .isDirectory)
        let other = scratch.appending(path: "other", directoryHint: .isDirectory)
        let git = harness.repo.git
        if withOrigin {
            try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
            try await git.run(["init", "--quiet", "--bare", "-b", "main"], in: origin)
            try await git.run(["remote", "add", "origin", origin.path], in: harness.repo.root)
            try await git.run(["push", "--quiet", "-u", "origin", "main"], in: harness.repo.root)
            try await git.run(["clone", "--quiet", origin.path, other.path], in: scratch)
        }
        let project = try await harness.host.perform(ProjectCommands.Open(path: harness.repo.root.path))
        return Fixture(harness: harness, projectId: try #require(project.id), origin: origin, other: other)
    }

    @Test func countsCommitsAheadAndBehindAndListsTheLastFiveOnTheBaseBranch() async throws {
        let fixture = try await makeFixture()
        defer { Task { await fixture.cleanUp() } }
        for index in 1...6 { try await fixture.commit("Local \(index)") }
        try await fixture.commitOnOrigin("Remote 1")

        let status = try await fixture.status()

        #expect(status.branch == "main")
        #expect(status.upstream == "origin/main")
        #expect(status.ahead == 6)
        #expect(status.behind == 1)
        #expect(status.error == nil)
        #expect(status.recent.map(\.subject) == ["Local 6", "Local 5", "Local 4", "Local 3", "Local 2"])
        #expect(status.recent.allSatisfy { $0.sha.count == 40 })
    }

    @Test func withoutAnUpstreamItReportsTheProblemInsteadOfFailing() async throws {
        let fixture = try await makeFixture(withOrigin: false)
        defer { Task { await fixture.cleanUp() } }

        let status = try await fixture.status()

        #expect(status.branch == "main")
        #expect(status.upstream == nil)
        #expect(status.ahead == 0 && status.behind == 0)
        #expect(status.error?.contains("no upstream") == true)
        #expect(!status.recent.isEmpty)
    }

    @Test func aFetchErrorComesBackInTheResult() async throws {
        let fixture = try await makeFixture()
        defer { Task { await fixture.cleanUp() } }
        try FileManager.default.removeItem(at: fixture.origin)

        let status = try await fixture.status()

        #expect(status.upstream == "origin/main")
        #expect(status.error?.contains("Couldn’t fetch origin") == true)
    }

    @Test func fetchesAtMostOnceAMinutePerProject() async throws {
        let fixture = try await makeFixture()
        defer { Task { await fixture.cleanUp() } }
        let first = try await fixture.status()
        #expect(first.behind == 0)

        try await fixture.commitOnOrigin("Remote 1")
        let cached = try await fixture.status()
        #expect(cached.behind == 0)
        #expect(cached.checkedAt == first.checkedAt)

        fixture.advanceClock(by: OriginFetchThrottle.interval + 1)
        let refreshed = try await fixture.status()
        #expect(refreshed.behind == 1)
        #expect(refreshed.checkedAt > first.checkedAt)
    }

    @Test func aSuccessfulPushLeavesNothingAheadOnTheNextCheck() async throws {
        let fixture = try await makeFixture()
        defer { Task { await fixture.cleanUp() } }
        try await fixture.commit("Local 1")
        try await fixture.commit("Local 2")
        #expect(try await fixture.status().ahead == 2)

        let pushed = try await fixture.push()

        #expect(pushed.ok)
        let after = try await fixture.status()
        #expect(after.ahead == 0)
        #expect(after.behind == 0)
        let head = try await fixture.git.run(["rev-parse", "main"], in: fixture.root).trimmed
        #expect(try await fixture.git.run(["rev-parse", "main"], in: fixture.origin).trimmed == head)
    }

    @Test func pushNeverForcesOverNewerOriginCommits() async throws {
        let fixture = try await makeFixture()
        defer { Task { await fixture.cleanUp() } }
        try await fixture.commitOnOrigin("Remote 1")
        let remoteHead = try await fixture.git.run(["rev-parse", "main"], in: fixture.origin).trimmed
        try await fixture.commit("Local 1")

        let pushed = try await fixture.push()

        #expect(!pushed.ok)
        #expect(!pushed.output.isEmpty)
        #expect(try await fixture.git.run(["rev-parse", "main"], in: fixture.origin).trimmed == remoteHead)
    }

    @Test func pushWithoutAnUpstreamSaysSo() async throws {
        let fixture = try await makeFixture(withOrigin: false)
        defer { Task { await fixture.cleanUp() } }

        let pushed = try await fixture.push()

        #expect(!pushed.ok)
        #expect(pushed.output.contains("no upstream"))
    }

    @Test func pushIsADaemonCommandOnlyAndNeverAnAgentTool() {
        #expect(!HandoffTool.allCases.contains { $0.rawValue.localizedCaseInsensitiveContains("push") })
        #expect(RemoteAccessPolicy.allows(command: ProjectCommands.Push.name))
        #expect(RemoteAccessPolicy.allows(command: ProjectCommands.OriginStatus.name))
    }

    @Test func commandsUseTheFrozenJSONShape() throws {
        let status = OriginStatus(
            branch: "main", upstream: nil, ahead: 1, behind: 0,
            recent: [OriginCommit(sha: "abc", subject: "Ship", date: Date(timeIntervalSince1970: 0))],
            checkedAt: Date(timeIntervalSince1970: 60)
        )
        let json = try #require(String(data: try CommandCoding.encoder.encode(status), encoding: .utf8))
        #expect(json.contains("\"date\":\"1970-01-01T00:00:00Z\""))
        #expect(json.contains("\"checkedAt\":\"1970-01-01T00:01:00Z\""))
        let args = try #require(String(data: try CommandCoding.envelope(ProjectCommands.Push(projectId: 7)).args, encoding: .utf8))
        #expect(args == "{\"projectId\":7}")
    }
}
