import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct RunEngineOrphanTests {
    typealias H = WorkflowHarness

    struct Orphan {
        let runID: Int64
        let intruder: RunEngine
        let intruderGate: ReplyGate
    }

    private func makeOrphan(_ h: H) async throws -> Orphan {
        let gate = ReplyGate()
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", .gated(gate), H.done("Resumed and built"))
        h.driver.script(H.review, .hang)
        let runID = try h.startWithoutWaiting(H.reviewOnly)
        try await waitUntil { h.driver.calls.count == 2 }

        let intruderGate = ReplyGate()
        let intruderDriver = ScriptedWorkflowDriver()
        intruderDriver.script("build", .gated(intruderGate))
        let intruder = RunEngine(database: h.database, driver: intruderDriver)
        try intruder.recover()
        try await waitUntil { intruderDriver.calls.count == 1 }

        gate.open(.done("Finished in the first process", branchHeads: [:], costUSD: 0))
        await h.engine.waitUntilIdle(runID: runID)
        #expect(!h.engine.isDriving(runID: runID))
        #expect(try h.run(runID).status == .running)
        return Orphan(runID: runID, intruder: intruder, intruderGate: intruderGate)
    }

    private func notes(_ h: H, runID: Int64) throws -> [ChatMessage] {
        try h.database.chatMessages(taskId: try h.run(runID).taskId).filter { $0.kind == .note }
    }

    private func releaseIntruder(_ orphan: Orphan) async {
        orphan.intruderGate.open(.done("Intruder finished", branchHeads: [:], costUSD: 0))
        await orphan.intruder.waitUntilIdle(runID: orphan.runID)
    }

    @Test func orphanedRunIsRevivedOnTheSecondCheckAndReachesItsNextStep() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let orphan = try await makeOrphan(h)
        let id = orphan.runID

        #expect(try h.engine.reviveOrphanedRuns() == [])
        #expect(!h.engine.isDriving(runID: id))
        #expect(try notes(h, runID: id).isEmpty)

        #expect(try h.engine.reviveOrphanedRuns() == [id])
        try await waitUntil { h.driver.calls.count == 6 }

        let builds = try h.steps(id).filter { $0.stepId == "build" }
        #expect(builds.map(\.status) == [.interrupted, .interrupted, .succeeded])
        let resumed = h.driver.calls[2]
        #expect(resumed.stepId == "build")
        #expect(resumed.start == .resume(interruptedRunStepID: try #require(builds[1].id)))
        #expect(h.driver.calls[3].stepId == DeliveryPipeline.checksID)
        #expect(h.driver.calls[4].stepId == DeliveryPipeline.gatesID)
        #expect(h.driver.calls[5].stepId == H.review)
        #expect(try h.run(id).currentStep == H.review)
        #expect(try h.run(id).status == .running)

        let posted = try notes(h, runID: id)
        #expect(posted.count == 1)
        #expect(posted.first?.runId == id)
        #expect(posted.first?.text.hasPrefix("Run “Refunds v2” had stopped moving at “") == true)
        #expect(posted.first?.text.hasSuffix("”, so Saturn picked it up again.") == true)
        #expect(ChatNotification(message: try #require(posted.first)) == nil)

        #expect(try h.engine.reviveOrphanedRuns() == [])
        #expect(try h.engine.reviveOrphanedRuns() == [])
        #expect(try notes(h, runID: id).count == 1)

        await releaseIntruder(orphan)
        #expect(try h.steps(id).filter { $0.stepId == "build" }.map(\.status) == [.interrupted, .interrupted, .succeeded])
        try await h.engine.cancel(try h.run(id))
    }

    @Test func liveWaitingPausedAndFinishedRunsAreNeverRevived() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), .hang, .hang, H.done())
        h.driver.script("plan", .result(.plan(H.plan)), .result(.plan(H.plan)), .result(.plan(H.plan)), .result(.plan(H.plan)))

        let finished = try await h.start(H.buildersOnly)
        try h.engine.resolveApproval(try h.run(finished), approved: true)
        await h.settle(finished)
        #expect(try h.run(finished).status == .succeeded)

        let liveID = try h.startWithoutWaiting(H.buildersOnly)
        try await waitUntil { h.driver.calls.count == 6 }

        let pausedID = try h.startWithoutWaiting(H.buildersOnly)
        try await waitUntil { h.driver.calls.count == 8 }
        try await h.engine.pause(try h.run(pausedID))
        #expect(try h.run(pausedID).status == .paused)

        let waiting = try await h.start(H.buildersOnly)
        #expect(try h.run(waiting).status == .waitingOnYou)

        for _ in 0..<3 {
            #expect(try h.engine.reviveOrphanedRuns() == [])
        }
        for id in [finished, liveID, pausedID, waiting] {
            #expect(try notes(h, runID: id).isEmpty)
        }
        #expect(h.driver.calls.count == 12)
        #expect(try h.run(pausedID).status == .paused)
        #expect(try h.run(waiting).status == .waitingOnYou)

        try await h.engine.cancel(try h.run(liveID))
        try await h.engine.cancel(try h.run(pausedID))
        try await h.engine.cancel(try h.run(waiting))
    }

    @Test func runningRunWithAHoldIsNotRevived() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", H.done())
        let id = try await h.start(H.buildersOnly)
        let held = try #require(try h.database.run(id: id))
        var forced = held
        forced.status = .running
        let updated = forced
        try await h.database.writer.write { db in try updated.update(db) }
        #expect(try h.hold(id) != nil)

        #expect(try h.engine.reviveOrphanedRuns() == [])
        #expect(try h.engine.reviveOrphanedRuns() == [])
        #expect(try notes(h, runID: id).isEmpty)
        try await h.engine.cancel(try h.run(id))
    }

    @Test func watchdogRevivesOnceAndStops() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let orphan = try await makeOrphan(h)
        let id = orphan.runID

        h.engine.startOrphanWatchdog(interval: .milliseconds(20))
        #expect(h.engine.isWatchingForOrphans)
        try await waitUntil { h.driver.calls.count == 4 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(try notes(h, runID: id).count == 1)
        #expect(h.engine.isDriving(runID: id))

        h.engine.stopOrphanWatchdog()
        #expect(!h.engine.isWatchingForOrphans)

        await releaseIntruder(orphan)
        try await h.engine.cancel(try h.run(id))
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while try !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
