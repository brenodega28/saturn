import Foundation
import Testing
@testable import SaturnCore

@MainActor
final class ScriptedBaseSync: BaseSyncing {
    var beforePush: [@MainActor () async throws -> Void] = []
    var alwaysReject = false
    private(set) var pushes: [BasePush] = []
    private(set) var advancedShas: [String] = []
    private(set) var notes: [String] = []

    func push(base: String, project: Project, git: GitClient) async -> BasePush {
        if !beforePush.isEmpty { try? await beforePush.removeFirst()() }
        let outcome = await attemptPush(base: base, project: project, git: git)
        pushes.append(outcome)
        return outcome
    }

    private func attemptPush(base: String, project: Project, git: GitClient) async -> BasePush {
        if alwaysReject { return .rejected("! [rejected] \(base) -> \(base) (fetch first)") }
        guard let result = try? await git.execute(["push", "origin", base], in: project.url) else { return .failed("push didn’t run") }
        guard result.succeeded else { return .rejected(result.standardError.trimmed) }
        return .pushed((try? await git.run(["rev-parse", base], in: project.url).trimmed) ?? "")
    }

    func advanced(project: Project, base: String, sha: String) {
        advancedShas.append(sha)
    }

    func note(_ text: String, project: Project) {
        notes.append(text)
    }

    var rejections: Int {
        pushes.filter { if case .rejected = $0 { true } else { false } }.count
    }
}

@MainActor
struct SharedOrigin {
    let url: URL
    let git: GitClient

    static func make(for root: URL, git: GitClient) async throws -> SharedOrigin {
        let url = DaemonTestPaths.shortDirectory("bo").appending(path: "origin.git", directoryHint: .isDirectory)
        try await git.run(["clone", "--bare", root.path, url.path], in: root)
        try await git.run(["remote", "add", "origin", url.path], in: root)
        try await git.run(["fetch", "origin"], in: root)
        return SharedOrigin(url: url, git: git)
    }

    func commitFromAnotherMachine(_ file: String) async throws {
        let scratch = DaemonTestPaths.shortDirectory("bc").appending(path: "clone", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch.deletingLastPathComponent()) }
        try await git.run(["clone", url.path, scratch.path], in: url)
        try "\(file)\n".write(to: scratch.appending(path: file), atomically: true, encoding: .utf8)
        try await git.run(["add", file], in: scratch)
        try await git.run(["-c", "user.name=Other", "-c", "user.email=other@example.com", "commit", "-m", "Add \(file)"], in: scratch)
        try await git.run(["push", "origin", "main"], in: scratch)
    }

    func file(_ file: String) async throws -> String? {
        let result = try await git.execute(["show", "main:\(file)"], in: url)
        return result.succeeded ? result.standardOutput : nil
    }

    func head() async throws -> String {
        try await git.run(["rev-parse", "main"], in: url).trimmed
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

extension FleetTrio {
    func project(on harness: DaemonHarness, id: Int64) throws -> Project {
        try #require(try harness.host.database.project(id: id))
    }

    func land(_ title: String, files: [String: String], on harness: DaemonHarness, projectId: Int64) async throws -> Run {
        let host = harness.host
        let project = try project(on: harness, id: projectId)
        let git = harness.repo.git
        let now = Date()
        let parent = try host.database.ensureMainChat(projectId: projectId)
        let task = try host.database.insert(Chat(
            projectId: projectId, title: title, body: "", source: .chat, status: .running, kind: .task,
            parentChatId: parent.id, createdAt: now, updatedAt: now
        ))
        let run = try host.database.insert(Run(
            projectId: projectId, taskId: task.id!, currentStep: DeliveryPipeline.mergeID, status: .queuedToMerge,
            startedAt: now, title: title
        ), state: RunEngineState())
        _ = try host.database.insert(RunStep(runId: run.id!, stepId: DeliveryPipeline.mergeID, status: .running, startedAt: now))
        let worktree = try await WorktreeManager(project: project, git: git).create(agent: "delivery-run-\(run.id!)", slug: Slug.make(title), from: "main")
        for (file, contents) in files {
            try contents.write(to: worktree.path.appending(path: file), atomically: true, encoding: .utf8)
        }
        try await git.run(["add", "-A"], in: worktree.path)
        try await git.run(["commit", "-m", title], in: worktree.path)
        _ = try host.mergeQueue.enqueue(run: run, deliveryBranch: worktree.branch!, baseBranch: "main")
        host.mergeQueue.kick(projectId: projectId)
        await host.mergeQueue.waitUntilIdle(projectId: projectId)
        await host.baseSync?.waitForFanOuts()
        return try #require(try host.database.run(id: run.id!))
    }

    func originHead() async throws -> String {
        try await home.repo.git.run(["rev-parse", "main"], in: origin).trimmed
    }

    func homeNotes() throws -> [String] {
        try notes(on: home, projectId: homeProject.id!)
    }
}

@MainActor
@Suite(.serialized)
struct BaseSyncTests {
    func queueFixture() async throws -> (MergeQueueTests.Fixture, ScriptedBaseSync, SharedOrigin) {
        let fixture = try MergeQueueTests.Fixture(harness: try await AgentHarness.make())
        let origin = try await SharedOrigin.make(for: fixture.root, git: fixture.git)
        let sync = ScriptedBaseSync()
        fixture.queue.baseSync = sync
        return (fixture, sync, origin)
    }

    @Test func aRejectedPushMergesAgainOnTopOfOriginOnce() async throws {
        let (fixture, sync, origin) = try await queueFixture()
        defer { fixture.harness.cleanUp(); origin.cleanUp() }
        sync.beforePush = [{ try await origin.commitFromAnotherMachine("other.txt") }]
        let run = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])

        await fixture.drain()

        #expect(sync.rejections == 1)
        #expect(sync.pushes.count == 2)
        #expect(sync.advancedShas.count == 1)
        #expect(try await origin.file("other.txt") == "other.txt\n")
        #expect(try await origin.file("alpha.txt") == "a\n")
        #expect(try await origin.head() == fixture.git.run(["rev-parse", "main"], in: fixture.root).trimmed)
        #expect(sync.advancedShas.first == (try await origin.head()))
        #expect(try fixture.notes().contains("Another machine moved the base while “Add alpha” merged. Saturn is merging it again on top of origin."))
        #expect(try fixture.harness.database.run(id: run.id!)?.status == .succeeded)
        #expect(sync.notes.isEmpty)
    }

    @Test func aPushRejectedTwiceLandsLocallyAndPostsOneNote() async throws {
        let (fixture, sync, origin) = try await queueFixture()
        defer { fixture.harness.cleanUp(); origin.cleanUp() }
        sync.alwaysReject = true
        let run = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])

        await fixture.drain()

        #expect(sync.pushes.count == 2)
        #expect(sync.advancedShas.isEmpty)
        #expect(sync.notes.count == 1)
        #expect(sync.notes.first?.hasPrefix("Merged “Add alpha” into main, but couldn’t push main to origin") == true)
        #expect(try await fixture.mainFile("alpha.txt") == "a\n")
        #expect(try await origin.file("alpha.txt") == nil)
        #expect(try fixture.harness.database.run(id: run.id!)?.status == .succeeded)
        #expect(try fixture.queue.item(runId: run.id!)?.state == .merged)
    }

    @Test func aDirectMergeRetriesARejectedPushOnTopOfOrigin() async throws {
        let (fixture, sync, origin) = try await queueFixture()
        defer { fixture.harness.cleanUp(); origin.cleanUp() }
        sync.beforePush = [{ try await origin.commitFromAnotherMachine("other.txt") }]
        let run = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])

        _ = try await fixture.driver.mergeDelivery(run, method: .mergeCommit)

        #expect(sync.rejections == 1)
        #expect(sync.pushes.count == 2)
        #expect(sync.advancedShas.count == 1)
        #expect(try await origin.file("other.txt") == "other.txt\n")
        #expect(try await origin.file("alpha.txt") == "a\n")
        #expect(try await origin.head() == fixture.git.run(["rev-parse", "main"], in: fixture.root).trimmed)
    }

    @Test func aSingleMachineProjectNeverPushes() async throws {
        let trio = try await FleetTrio.make()
        let before = try await trio.originHead()

        let run = try await trio.land("Add alpha", files: ["alpha.txt": "a\n"], on: trio.home, projectId: trio.homeProject.id!)

        #expect(run.status == .succeeded)
        #expect(try await trio.originHead() == before)
        #expect(try await trio.head(of: trio.home) != before)
        let push = await trio.home.host.baseSync?.push(base: "main", project: trio.homeProject, git: trio.home.repo.git)
        #expect(push == .skipped)
        await trio.cleanUp()
    }

    @Test func landingOnAMemberPushesAndEveryMachinePullsIt() async throws {
        let trio = try await FleetTrio.make()
        let member = try await trio.addMachine(trio.member)
        _ = try await trio.addMachine(trio.relay)

        let run = try await trio.land("Add alpha", files: ["alpha.txt": "a\n"], on: trio.member, projectId: member.memberProjectID)

        #expect(run.status == .succeeded)
        let landed = try await trio.head(of: trio.member)
        #expect(try await trio.originHead() == landed)
        #expect(try await trio.head(of: trio.home) == landed)
        #expect(try await trio.head(of: trio.relay) == landed)
        #expect(try trio.homeNotes().filter { $0.hasPrefix("Couldn’t") }.isEmpty)
        await trio.cleanUp()
    }

    @Test func aDirtyOrOffBaseCheckoutIsLeftAloneAndReportedAtHome() async throws {
        let trio = try await FleetTrio.make()
        let member = try await trio.addMachine(trio.member)
        _ = try await trio.addMachine(trio.relay)
        let relayBefore = try await trio.head(of: trio.relay)
        let homeBefore = try await trio.head(of: trio.home)
        try "edited\n".write(to: trio.relay.repo.root.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try await trio.home.repo.git.run(["checkout", "-b", "side"], in: trio.home.repo.root)

        _ = try await trio.land("Add alpha", files: ["alpha.txt": "a\n"], on: trio.member, projectId: member.memberProjectID)

        #expect(try await trio.originHead() == trio.head(of: trio.member))
        #expect(try await trio.head(of: trio.relay) == relayBefore)
        #expect(try await trio.head(of: trio.home) == homeBefore)
        let notes = try trio.homeNotes()
        #expect(notes.contains { $0.hasPrefix("Couldn’t update \(trio.relay.host.identity.name):") && $0.contains("uncommitted changes") })
        #expect(notes.contains { $0.hasPrefix("Couldn’t update \(trio.home.host.identity.name):") && $0.contains("isn’t on main") })
        await trio.cleanUp()
    }

    @Test func aMachineWithoutOriginSkipsThePushWithANoteAtHome() async throws {
        let trio = try await FleetTrio.make()
        let member = try await trio.addMachine(trio.member)
        let before = try await trio.originHead()
        try await trio.member.repo.git.run(["remote", "remove", "origin"], in: trio.member.repo.root)

        let run = try await trio.land("Add alpha", files: ["alpha.txt": "a\n"], on: trio.member, projectId: member.memberProjectID)

        #expect(run.status == .succeeded)
        #expect(try await trio.originHead() == before)
        #expect(try trio.homeNotes().contains { $0.contains("has no origin remote") })
        await trio.cleanUp()
    }

    @Test func onlyTheHomeCanAskAMachineToPullItsBase() async throws {
        let trio = try await FleetTrio.make()
        let member = try await trio.addMachine(trio.member)
        let relay = try await trio.addMachine(trio.relay)

        let refused = await commandFailure {
            _ = try await trio.member.host.fleetServices.router!.send(
                ProjectMachineCommands.PullBase(projectID: relay.memberProjectID, sha: "abc"), to: trio.relayID
            )
        }

        #expect(refused?.code == .forbidden)
        #expect(member.memberProjectID > 0)
        await trio.cleanUp()
    }
}
