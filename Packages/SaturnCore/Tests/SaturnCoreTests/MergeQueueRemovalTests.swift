import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct MergeQueueRemovalTests {
    typealias Fixture = MergeQueueTests.Fixture

    func makeFixture() async throws -> Fixture { try await MergeQueueTests().makeFixture() }

    func setState(_ state: MergeQueueState, error: String? = nil, of run: Run, in fixture: Fixture) async throws {
        try await fixture.harness.database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = ?, error = ? WHERE runId = ?", arguments: [state.rawValue, error, run.id!])
        }
        fixture.queue.refresh()
    }

    func taskNotes(of run: Run, in fixture: Fixture) throws -> [String] {
        try fixture.notes(in: try #require(try fixture.harness.database.task(id: run.taskId)))
    }

    func expectRemoved(_ run: Run, in fixture: Fixture) async throws {
        #expect(try fixture.state(of: run) == .removed)
        #expect(try fixture.harness.database.run(id: run.id!)?.status == .cancelled)
        #expect(try await fixture.git.hasCommit("refs/heads/\(run.deliveryBranch!)", in: fixture.root))
        #expect(try await !fixture.harness.repo.manager.list().contains { $0.agent == "delivery-run-\(run.id!)" })
        #expect(try taskNotes(of: run, in: fixture) == [MergeQueue.removedNote(branch: run.deliveryBranch)])
        #expect(try fixture.notes().contains("Removed “\(run.title)” from the merge queue."))
        #expect(!fixture.queue.entries.contains { $0.taskId == run.taskId })
    }

    @Test func removingAQueuedTaskCancelsItsRunKeepsItsBranchAndTheNextTaskMerges() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])

        try await fixture.queue.remove(taskId: alpha.taskId)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        try await expectRemoved(alpha, in: fixture)
        #expect(try fixture.state(of: beta) == .merged)
        #expect(try await fixture.git.execute(["show", "main:alpha.txt"], in: fixture.root).succeeded == false)
        await #expect(throws: MergeQueueError.notQueued(alpha.taskId)) { try await fixture.queue.remove(taskId: alpha.taskId) }
    }

    @Test func removingATaskOthersWaitForReleasesThem() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        try await setState(.conflict, of: alpha, in: fixture)
        try fixture.queue.hold(taskId: beta.taskId, until: alpha.taskId)

        try await fixture.queue.remove(taskId: alpha.taskId)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        try await expectRemoved(alpha, in: fixture)
        let released = try #require(try fixture.queue.item(runId: beta.id!))
        #expect(released.state == .merged)
        #expect(released.holdUntilTaskId == nil)
    }

    @Test func removingAHeldTaskTakesItOutOfLine() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        try fixture.queue.hold(taskId: alpha.taskId, until: 4242)

        try await fixture.queue.remove(taskId: alpha.taskId)

        try await expectRemoved(alpha, in: fixture)
        #expect(try fixture.queue.item(runId: alpha.id!)?.holdUntilTaskId == nil)
        #expect(fixture.queue.entries.isEmpty)
    }

    @Test func aTaskThatIsMergingCantBeRemovedAndNothingChanges() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        try await setState(.merging, of: alpha, in: fixture)

        await #expect(throws: MergeQueueError.invalid("Task \(alpha.taskId) is merging right now, so it can’t be removed. Wait for the merge to finish.")) {
            try await fixture.queue.remove(taskId: alpha.taskId)
        }

        #expect(try fixture.state(of: alpha) == .merging)
        #expect(try fixture.harness.database.run(id: alpha.id!)?.status == .queuedToMerge)
        #expect(try await fixture.harness.repo.manager.list().contains { $0.agent == "delivery-run-\(alpha.id!)" })
        #expect(try taskNotes(of: alpha, in: fixture).isEmpty)
    }

    @Test func aBlockedTaskAtTheFrontCanBeRemovedSoTheNextMergesAndItThenCloses() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let blocked = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let next = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        try await setState(.failed, error: MergeQueue.blockedPrefix + "The main checkout has uncommitted changes.", of: blocked, in: fixture)
        await fixture.drain()
        #expect(try fixture.state(of: next) == .queued)

        try await fixture.queue.remove(taskId: blocked.taskId)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        try await expectRemoved(blocked, in: fixture)
        #expect(try fixture.state(of: next) == .merged)
        #expect(try await fixture.mainFile("beta.txt") == "b\n")
        let chat = ChatSession(runtime: fixture.harness.runtime, engine: fixture.engine, driver: fixture.driver)
        let task = try #require(try fixture.harness.database.task(id: blocked.taskId))
        let closed = try await chat.close(task, as: .dropped, in: fixture.harness.project, git: fixture.git)
        #expect(closed.closedAt != nil)
    }

    @Test func removingAConflictStopsTheMergeAgentsWorkOnIt() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        let third = try await fixture.approvedRun("Rewrite readme again", files: ["README.md": "third\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let merger = try #require(fixture.merger)
        #expect(fixture.queue.mergeAgents.current[fixture.projectId] == second.taskId)
        #expect(fixture.queue.mergeAgents.waiting(projectId: fixture.projectId) == [third.taskId])
        _ = try await fixture.driver.receive(.takeMergeConflict(taskID: second.taskId), from: merger.id!)
        #expect(try fixture.harness.database.agent(id: merger.id!)?.worktreePath != nil)

        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent
        #expect(fixture.driver.tools(for: commander).contains(.removeFromMergeQueue))
        let reply = try await fixture.driver.receive(.removeFromMergeQueue(taskID: second.taskId), from: commander.id!)
        #expect(reply.contains("Removed task \(second.taskId)"))

        try await expectRemoved(second, in: fixture)
        #expect(try fixture.harness.database.agent(id: merger.id!)?.worktreePath == nil)
        try await fixture.waitForMerger(prompts: 2)
        #expect(fixture.queue.mergeAgents.current[fixture.projectId] == third.taskId)
        #expect(fixture.mergerPrompts.last?.prompt.contains("task \(third.taskId)") == true)
    }

    @Test func theMergeAgentRemovesATaskTheUserRuledOut() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let merger = try #require(fixture.merger)
        #expect(fixture.driver.tools(for: merger).contains(.removeFromMergeQueue))
        #expect(AgentKind.mergerPrompt.contains(HandoffTool.removeFromMergeQueue.qualifiedName))

        let reply = try await fixture.driver.receive(.removeFromMergeQueue(taskID: second.taskId), from: merger.id!)

        #expect(reply.contains(HandoffTool.reportToCommander.qualifiedName))
        try await expectRemoved(second, in: fixture)
        #expect(fixture.queue.mergeAgents.current[fixture.projectId] == nil)
    }

    @Test func theToolRefusesATaskThatIsMergingWithAReadableLine() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        try await setState(.merging, of: alpha, in: fixture)
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent

        await #expect(throws: HandoffError.notAllowed("Task \(alpha.taskId) is merging right now, so it can’t be removed. Wait for the merge to finish.")) {
            _ = try await fixture.driver.receive(.removeFromMergeQueue(taskID: alpha.taskId), from: commander.id!)
        }
        #expect(try fixture.state(of: alpha) == .merging)
    }

    @Test func theToolDecodesItsTaskId() throws {
        let decoded = try HandoffTool.removeFromMergeQueue.decode(.object(["task_id": .number(7)]))
        #expect(decoded == .removeFromMergeQueue(taskID: 7))
        #expect(HandoffTool.mergeQueueTools.contains(.removeFromMergeQueue))
    }
}
