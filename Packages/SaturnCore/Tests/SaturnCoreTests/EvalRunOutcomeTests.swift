import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite struct EvalRunOutcomeTests {
    typealias H = WorkflowHarness

    func outcome(_ h: H, _ id: Int64) throws -> EvalOutcome? {
        try h.database.evalTags(runId: id).outcome
    }

    func approved(_ h: H, _ crew: PipelineCrew = H.buildersOnly) async throws -> Int64 {
        let id = try await h.startBuilding(crew)
        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        return id
    }

    @Test func aRunStillInProgressHasNoOutcome() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        let id = try await h.startBuilding(H.buildersOnly)
        #expect(try h.hold(id)?.reason == .approval)
        #expect(try outcome(h, id) == nil)
    }

    @Test func aRunMergedWithoutReworkIsMergedFirstTry() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        let id = try await approved(h)
        #expect(try h.run(id).mergedAt != nil)
        #expect(try outcome(h, id) == .mergedFirstTry)
    }

    @Test func aRunSentBackAtApprovalThenMergedIsMergedAfterRework() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done())
        let id = try await h.startBuilding(H.buildersOnly)
        try h.engine.resolveApproval(try h.run(id), approved: false, note: "Add a confirmation dialog")
        await h.settle(id)
        #expect(try outcome(h, id) == nil)
        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        #expect(try outcome(h, id) == .mergedAfterRework)
    }

    @Test func aRunWhoseCheckFailedOnceThenMergedIsMergedAfterRework() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done())
        h.driver.script(H.review, H.verdict(StepOutcome.changesRequested, "Missing a test"), H.verdict(StepOutcome.approved))
        let id = try await approved(h, H.reviewOnly)
        #expect(try outcome(h, id) == .mergedAfterRework)
    }

    @Test func aDeliveredRunMergedLaterIsTaggedWhenTheMergeLands() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery", baseBranch: "main"))]
        let id = try await approved(h)
        #expect(try outcome(h, id) == nil)
        try await h.engine.mergeDelivery(try h.run(id), method: .squash)
        #expect(try outcome(h, id) == .mergedFirstTry)
    }

    @Test func aRunFailedForGoodIsFailedAndARetryThatMergesUpgradesIt() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .failure("nope"), H.done())
        let id = try await h.startBuilding(H.buildersOnly)
        try h.engine.resolveFailure(try h.run(id), retry: false)
        #expect(try outcome(h, id) == .failed)

        try h.engine.retryStep(try h.run(id))
        await h.settle(id)
        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        #expect(try outcome(h, id) == .mergedFirstTry)
    }

    @Test func aCancelledRunIsClosed() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .hang)
        h.driver.script(DeliveryPipeline.planID, .result(.plan(H.plan)))
        let id = try h.startWithoutWaiting(H.buildersOnly)
        let deadline = ContinuousClock.now + .seconds(5)
        while h.driver.spawnCalls.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try await h.engine.cancel(try h.run(id))
        #expect(try outcome(h, id) == .closed)
    }

    @Test func closingTheTaskOfAWaitingRunIsClosedOnlyOnceTheRunStops() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .failure("nope"))
        let id = try await h.startBuilding(H.buildersOnly)
        let task = try h.task(of: id)
        try h.database.setClosed(taskId: task.id!, reason: .dropped, at: .now)
        #expect(try outcome(h, id) == nil)
        try h.engine.resolveFailure(try h.run(id), retry: false)
        #expect(try outcome(h, id) == .failed)
    }

    @Test func closingTheTaskOfAStoppedRunWithoutAnOutcomeIsClosed() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery", baseBranch: "main"))]
        let id = try await approved(h)
        #expect(try outcome(h, id) == nil)
        try h.database.setClosed(taskId: try h.task(of: id).id!, reason: .dropped, at: .now)
        #expect(try outcome(h, id) == .closed)
    }

    @Test func aMergedOutcomeIsNeverReplacedByAWeakerOne() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        let id = try await approved(h)
        try h.database.setClosed(taskId: try h.task(of: id).id!, reason: .done, at: .now)
        try await h.database.writer.write { db in
            try db.execute(sql: "UPDATE run SET status = 'failed' WHERE id = ?", arguments: [id])
            try RunOutcome.settle(runId: id, db)
        }
        #expect(try outcome(h, id) == .mergedFirstTry)
    }

    @Test func aFailedOutcomeIsNotDowngradedToClosed() throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: FileManager.default.temporaryDirectory)
        let task = try database.insert(Chat(projectId: project.id!, title: "T", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        try database.writer.write { db in
            try db.execute(sql: "INSERT INTO run (id, projectId, taskId, workflow, status, startedAt, title, workflowSnapshot) VALUES (1, ?, ?, 'delivery', 'failed', ?, 'T', '')", arguments: [project.id!, task.id!, Date()])
            try RunOutcome.settle(runId: 1, db)
            try db.execute(sql: "UPDATE run SET status = 'cancelled' WHERE id = 1")
            try RunOutcome.settle(runId: 1, db)
        }
        #expect(try database.evalTags(runId: 1).outcome == .failed)
    }

    @Test func theMigrationBackfillsOutcomesFromEachRunsRecordedState() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v42-chat-providers")
        let now = Date()
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'p', '/tmp/p', 1, ?, ?)", arguments: [now, now])
            for task in 1...7 {
                let closedAt: Date? = task == 6 ? now : nil
                try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, kind, closedAt, createdAt, updatedAt) VALUES (?, 1, 'T', 'chat', 'incoming', 'task', ?, ?, ?)", arguments: [task, closedAt, now, now])
            }
            let runs: [(Int, String, Date?)] = [
                (1, "succeeded", now), (2, "succeeded", now), (3, "cancelled", nil),
                (4, "failed", nil), (5, "running", nil), (6, "succeeded", nil), (7, "waiting_on_you", nil),
            ]
            for (id, status, mergedAt) in runs {
                try db.execute(
                    sql: "INSERT INTO run (id, projectId, taskId, workflow, status, outcome, startedAt, title, workflowSnapshot, mergedAt) VALUES (?, 1, ?, 'delivery', ?, 'Merged x into main.', ?, 'T', '', ?)",
                    arguments: [id, id, status, now, mergedAt]
                )
            }
            try db.execute(sql: "INSERT INTO runStep (runId, stepId, status, outcome, startedAt) VALUES (2, 'approve', 'succeeded', 'changes_requested', ?)", arguments: [now])
            try db.execute(sql: "INSERT INTO runStep (runId, stepId, status, outcome, startedAt) VALUES (2, 'approve', 'succeeded', 'approved', ?)", arguments: [now])
            try db.execute(sql: "INSERT INTO runStep (runId, stepId, status, outcome, startedAt) VALUES (1, 'check:reviewer', 'succeeded', 'approved', ?)", arguments: [now])
        }

        try AppDatabase.migrator.migrate(queue)

        let rows = try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT id, evalOutcome, configTag, outcome FROM run ORDER BY id")
        }
        let outcomes = rows.map { ($0["evalOutcome"] as String?) }
        #expect(outcomes == ["mergedFirstTry", "mergedAfterRework", "closed", "failed", nil, "closed", nil])
        #expect(rows.allSatisfy { ($0["configTag"] as String?) == nil })
        #expect(rows.allSatisfy { ($0["outcome"] as String?) == "Merged x into main." })
        let database = AppDatabase(replicaWriter: queue)
        #expect(try database.evalTags(runId: 1) == RunEvalTags(outcome: .mergedFirstTry))
        #expect(try database.evalTags(runId: 2).outcome == .mergedAfterRework)
        #expect(try database.evalTags(runId: 5) == RunEvalTags())
    }

    @Test func aMalformedConfigTagReadsAsUntagged() throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: FileManager.default.temporaryDirectory)
        let task = try database.insert(Chat(projectId: project.id!, title: "T", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        try database.writer.write { db in
            try db.execute(sql: "INSERT INTO run (id, projectId, taskId, workflow, status, startedAt, title, workflowSnapshot, evalOutcome, configTag) VALUES (1, ?, ?, 'delivery', 'running', ?, 'T', '', 'bogus', '{nope')", arguments: [project.id!, task.id!, Date()])
        }
        #expect(try database.evalTags(runId: 1) == RunEvalTags())
    }
}
