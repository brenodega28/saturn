import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct AutoMergeEngineTests {
    typealias H = WorkflowHarness

    func startVibe(_ h: H, inbox: PilotInbox, crew: PipelineCrew) async throws -> Int64 {
        let made = try h.makeTask()
        try await h.database.writer.write { db in try db.execute(sql: "UPDATE task SET autoMerge = 1 WHERE id = ?", arguments: [made.id]) }
        let task = try #require(try h.database.task(id: made.id!))
        _ = try h.database.insert(Agent(
            projectId: task.projectId, role: AgentKind.pilot.rawValue, name: "Pilot", status: .idle, readOnly: true, taskId: task.id, createdAt: .now, updatedAt: .now
        ))
        h.driver.script(DeliveryPipeline.planID, .result(.plan(H.plan)))
        let run = try h.engine.start(task: task, project: h.project, crew: crew)
        let id = try #require(run.id)
        await h.engine.waitUntilIdle(runID: id)
        return id
    }

    @Test func anAutoMergeTaskSendsGatesToThePilotAndQueuesTheMergeWithoutApproval() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let inbox = PilotInbox(h)
        h.driver.script("build", H.done())
        h.driver.script("gates", GateStepEngineTests.gates([GateStepEngineTests.dependency]))
        h.driver.script(H.review, H.verdict(StepOutcome.approved, "Looks good"))
        h.driver.finishReplies = [.success(FinishResult(summary: "Queued to merge", baseBranch: "main", queuedToMerge: true))]

        let id = try await startVibe(h, inbox: inbox, crew: H.reviewOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .gates && hold.handledBy == .pilot)
        #expect(try h.database.chatRequests(runId: id).isEmpty)
        #expect(inbox.briefs.first?.brief.contains("`continue` or `retry`") == true)
        #expect(inbox.briefs.first?.brief.contains("• Decide: New dependency: left-padder (Dev 1 · package.json)") == true)

        try h.engine.resolvePilotHold(try h.run(id), action: .continue)
        await h.settle(id)

        #expect(try h.run(id).status == .queuedToMerge)
        #expect(h.driver.finishCalls == [id])
        #expect(try h.database.chatRequests(runId: id).isEmpty)
        let approve = try #require(try h.steps(id).last { $0.stepId == "approve" })
        #expect(approve.outcome == StepOutcome.approved && approve.status == .succeeded)
        #expect(approve.output?.contains("Auto-approved (Vibe mode)") == true)
        #expect(try h.steps(id).map(\.stepId) == ["plan", "build", "checks", "gates", "check:reviewer", "approve", "merge"])
    }

    @Test func aPilotRetryOnGatesSendsTheWorkBackToTheBuilders() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let inbox = PilotInbox(h)
        h.driver.script("build", H.done(), H.done())
        h.driver.script("gates", GateStepEngineTests.gates([GateStepEngineTests.dependency]), GateStepEngineTests.gates([]))

        let id = try await startVibe(h, inbox: inbox, crew: H.buildersOnly)
        try h.engine.resolvePilotHold(try h.run(id), action: .retry, note: "Drop the new dependency")
        await h.settle(id)

        #expect(h.driver.spawnCalls.last?.feedback?.summary == "Drop the new dependency")
        #expect(try h.steps(id).map(\.stepId) == ["plan", "build", "checks", "gates", "build", "checks", "gates", "approve", "merge"])
    }

    @Test func exhaustedCheckerRoundsStillWaitForTheUser() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let inbox = PilotInbox(h)
        h.driver.script("build", H.done(), H.done(), H.done())
        h.driver.script(H.review,
            H.verdict(StepOutcome.changesRequested, "1"), H.verdict(StepOutcome.changesRequested, "2"), H.verdict(StepOutcome.changesRequested, "3"))

        let id = try await startVibe(h, inbox: inbox, crew: H.reviewOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .loopLimit && hold.handledBy == .user)
        #expect(try h.database.chatRequests(runId: id).last?.kind == .loopLimit)
        #expect(inbox.briefs.isEmpty)
        #expect(h.driver.finishCalls.isEmpty)
    }

    @Test func aSpecTaskStillWaitsForApproval() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        let id = try await h.startBuilding(H.buildersOnly)
        #expect(try h.hold(id)?.reason == .approval)
        #expect(h.driver.finishCalls.isEmpty)
    }
}
