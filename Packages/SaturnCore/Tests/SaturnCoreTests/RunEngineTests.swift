import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct RunEngineTests {
    typealias H = WorkflowHarness

    @Test func aBuilderReviewerAndQARunPlansBuildsChecksApprovesAndQueuesTheMerge() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan, costUSD: 0.5)))
        h.driver.script("build", H.done("Built v1", cost: 2), H.done("Fixed the refund rounding", cost: 1))
        h.driver.script(H.review,
            H.verdict(StepOutcome.changesRequested, "Rounding is wrong", issues: [ReviewIssue(description: "Use cents", file: "refunds.py", agent: "Dev 1")], cost: 0.25),
            H.verdict(StepOutcome.approved, "Looks good", cost: 0.25))
        h.driver.script(H.test, H.verdict(StepOutcome.passed, "All green", cost: 0.5))
        h.driver.finishReplies = [.success(FinishResult(summary: "Queued to merge", baseBranch: "main", queuedToMerge: true))]

        let id = try await h.start()

        let run = try h.run(id)
        #expect(run.workflow == Pipeline.workflowID)
        #expect(run.workflowSnapshot.isEmpty)
        #expect(run.endAction == nil)
        #expect(run.status == .waitingOnYou)
        #expect(try h.task(of: id).status == .waitingOnYou)
        #expect(try h.hold(id)?.reason == .approval)
        #expect(h.engine.waitingReason(runID: id)?.reason == .approval)
        #expect(h.engine.activeRuns(projectID: try #require(h.project.id)).map(\.id) == [id])
        #expect(try h.database.openChatRequests(projectId: try #require(h.project.id)).map(\.kind) == [.approval])
        #expect(h.engine.pipeline(for: run).steps.map(\.id) == ["plan", "build", "checks", "gates", "check:reviewer", "check:qa", "approve", "merge"])
        #expect(try h.run(id).currentStep == "approve")
        try h.engine.resolveApproval(try h.run(id), approved: true, note: "Ship it")
        await h.settle(id)

        let queued = try h.run(id)
        #expect(queued.status == .queuedToMerge)
        #expect(queued.costUSD == 4.5)
        #expect(h.driver.finishCalls == [id])

        let steps = try h.steps(id)
        #expect(steps.map(\.stepId) == ["plan", "build", "checks", "gates", "check:reviewer", "build", "checks", "gates", "check:reviewer", "check:qa", "approve", "merge"])
        #expect(steps.map(\.iteration) == [1, 1, 1, 1, 1, 2, 2, 2, 2, 1, 1, 1])
        #expect(steps.map(\.outcome) == ["done", "done", "passed", "passed", "changes_requested", "done", "passed", "passed", "approved", "passed", "approved", nil])
        #expect(steps.map(\.costUSD) == [0.5, 2, 0, 0, 0.25, 1, 0, 0, 0.25, 0.5, 0, 0])

        let secondBuild = try #require(h.driver.spawnCalls.last)
        #expect(secondBuild.iteration == 2)
        #expect(secondBuild.feedback?.fromStep == H.review)
        #expect(secondBuild.feedback?.issues.first?.file == "refunds.py")
        #expect(h.driver.spawnCalls.first?.feedback == nil)

        let qa = try #require(h.driver.agentCalls.last)
        #expect(qa.step.id == H.test)
        #expect(qa.step.tests)
        #expect(qa.step.profile == "qa-tester")
        #expect(qa.kind == .checker)
        #expect(qa.inputs.plan == H.plan)
        #expect(qa.inputs.latestVerdict?.outcome == StepOutcome.approved)
        #expect(qa.inputs.feedback == nil)
        #expect(qa.inputs.previousOutputs.map(\.stepId) == ["plan", "build", "checks", "gates", "check:reviewer", "build", "checks", "gates", "check:reviewer"])

        #expect(try h.database.engineState(runId: id).loopCounts[Pipeline.roundsKey] == 1)
    }

    @Test func aBuildersOnlyRunGoesFromBuildStraightToApproveAndMerge() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())

        let id = try await h.startBuilding(H.buildersOnly)
        #expect(try h.hold(id)?.reason == .approval)
        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)

        let run = try h.run(id)
        #expect(run.status == .succeeded)
        #expect(run.mergedAt != nil)
        #expect(run.endedAt != nil)
        #expect(try h.task(of: id).status == .done)
        #expect(h.driver.finishCalls == [id])
        #expect(try h.steps(id).map(\.stepId) == ["plan", "build", "checks", "gates", "approve", "merge"])
        #expect(h.engine.activeRuns(projectID: try #require(h.project.id)).isEmpty)
        #expect(try h.database.openChatRequests(projectId: try #require(h.project.id)).isEmpty)
    }

    @Test func aFailedCheckSendsTheWorkBackAndEveryCheckerRunsAgain() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done())
        h.driver.script(H.review, H.verdict(StepOutcome.approved), H.verdict(StepOutcome.approved))
        h.driver.script(H.test, H.verdict(StepOutcome.failed, "Totals are wrong"), H.verdict(StepOutcome.passed))

        let id = try await h.startBuilding()

        #expect(h.driver.calledSteps == ["plan", "build", H.review, H.test, "build", H.review, H.test])
        #expect(h.driver.spawnCalls.last?.feedback?.fromStep == H.test)
        #expect(h.driver.spawnCalls.last?.feedback?.summary == "Totals are wrong")
        #expect(try h.hold(id)?.reason == .approval)
    }

    @Test func threeFailedRoundsHoldTheRunUntilTheUserContinues() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done(), H.done(), H.done())
        h.driver.script(H.review,
            H.verdict(StepOutcome.changesRequested, "1"), H.verdict(StepOutcome.changesRequested, "2"),
            H.verdict(StepOutcome.changesRequested, "3"), H.verdict(StepOutcome.approved))

        let id = try await h.startBuilding(H.reviewOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .loopLimit)
        #expect(hold.stepId == H.review)
        #expect(hold.message == "“reviewer” failed 3 rounds")
        #expect(try h.run(id).status == .waitingOnYou)
        #expect(try h.database.chatRequests(runId: id).last?.kind == .loopLimit)
        #expect(h.driver.spawnCalls.count == 3)

        try h.engine.resolveLoopLimit(try h.run(id), continueOnce: true)
        await h.settle(id)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.steps(id).filter { $0.stepId == "build" }.map(\.iteration) == [1, 2, 3, 4])
        #expect(h.driver.spawnCalls.last?.feedback?.summary == "3")
        let state = try h.database.engineState(runId: id)
        #expect(state.extraLoops[Pipeline.roundsKey] == 1)
        #expect(state.loopCounts[Pipeline.roundsKey] == 3)
    }

    @Test func loopLimitCanFailTheRun() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done(), H.done())
        h.driver.script(H.review, H.verdict(StepOutcome.changesRequested), H.verdict(StepOutcome.changesRequested), H.verdict(StepOutcome.changesRequested))
        let id = try await h.startBuilding(H.reviewOnly)

        try h.engine.resolveLoopLimit(try h.run(id), continueOnce: false)

        #expect(try h.run(id).status == .failed)
        #expect(try h.task(of: id).status == .failed)
        #expect(try h.hold(id) == nil)
        #expect(try h.database.chatRequests(runId: id).map(\.status) == [.answered])
        #expect(try h.database.chatRequests(runId: id).last?.response == "fail")
    }

    @Test func aBuildThatCommitsNothingAsksBeforeTheWorkIsCheckedAgain() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(heads: ["crew/dev-1": "a1"]), H.done(heads: ["crew/dev-1": "a1"]))
        h.driver.script(H.review, H.verdict(StepOutcome.changesRequested, "Fix it"), H.verdict(StepOutcome.approved))

        let id = try await h.startBuilding(H.reviewOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .loopLimit)
        #expect(hold.stepId == "build")
        #expect(hold.message.contains("changed nothing"))
        #expect(h.driver.calledSteps == ["plan", "build", H.review, "build"])
        #expect(try h.steps(id).last?.status == .succeeded)

        try h.engine.resolveLoopLimit(try h.run(id), continueOnce: true)
        await h.settle(id)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(h.driver.calledSteps == ["plan", "build", H.review, "build", H.review])
    }

    @Test func aBuildWithNewCommitsGoesStraightToReview() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(heads: ["crew/dev-1": "a1"]), H.done(heads: ["crew/dev-1": "a2"]))
        h.driver.script(H.review, H.verdict(StepOutcome.changesRequested, "Fix it"), H.verdict(StepOutcome.approved))

        let id = try await h.startBuilding(H.reviewOnly)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(h.driver.calledSteps == ["plan", "build", H.review, "build", H.review])
    }

    @Test func approvalRejectionLoopsBackWithTheNote() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done())
        h.driver.script(H.review, H.verdict(StepOutcome.approved), H.verdict(StepOutcome.approved))

        let id = try await h.startBuilding(H.reviewOnly)
        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.database.chatRequests(runId: id).last?.kind == .approval)

        try h.engine.resolveApproval(try h.run(id), approved: false, note: "Add a confirmation dialog")
        await h.settle(id)

        let rebuild = try #require(h.driver.spawnCalls.last)
        #expect(rebuild.iteration == 2)
        #expect(rebuild.feedback?.fromStep == "approve")
        #expect(rebuild.feedback?.summary == "Add a confirmation dialog")
        #expect(try h.hold(id)?.reason == .approval)

        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        #expect(try h.run(id).status == .succeeded)
        #expect(try h.steps(id).filter { $0.stepId == "approve" }.map(\.outcome) == [StepOutcome.changesRequested, StepOutcome.approved])
    }

    @Test func pathGlobsMatch() {
        #expect(PathGlob("**/migrations/**").matches("app/db/migrations/0001.py"))
        #expect(PathGlob("**/migrations/**").matches("migrations/0001.py"))
        #expect(PathGlob("*.sql").matches("db/schema.sql"))
        #expect(!PathGlob("src/*.swift").matches("src/deep/file.swift"))
        #expect(PathGlob("src/**/*.swift").matches("src/deep/file.swift"))
        #expect(PathGlob("src/**/*.swift").matches("src/file.swift"))
        #expect(PathGlob("docs/").matches("docs/guide/intro.md"))
        #expect(PathGlob("file?.txt").matches("file1.txt"))
        #expect(!PathGlob("payments/*").matches("src/payments/x.py"))
    }

    @Test func aFailingStepAsksAndRetries() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .failure("boom"), H.done())

        let id = try await h.startBuilding(H.buildersOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .stepFailed)
        #expect(try h.run(id).lastError == "boom")
        #expect(try h.database.chatRequests(runId: id).last?.kind == .failure)

        try h.engine.resolveFailure(try h.run(id), retry: true)
        await h.settle(id)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.run(id).lastError == nil)
        #expect(h.driver.spawnCalls.map(\.step.attempt) == [1, 2])
        #expect(h.driver.spawnCalls.last?.step.start == .retry(previousRunStepID: try #require(hold.runStepId)))
        #expect(try h.steps(id).filter { $0.stepId == "build" }.map(\.status) == [.failed, .succeeded])
    }

    @Test func aFailedStepCanFailTheRunAndRetryRevivesIt() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .failure("nope"), H.done())

        let id = try await h.startBuilding(H.buildersOnly)
        #expect(h.driver.spawnCalls.count == 1)
        try h.engine.resolveFailure(try h.run(id), retry: false)
        #expect(try h.run(id).status == .failed)
        #expect(try h.task(of: id).status == .failed)
        #expect(try h.database.chatRequests(runId: id).last?.response == "fail")

        try h.engine.retryStep(try h.run(id))
        await h.settle(id)
        #expect(try h.hold(id)?.reason == .approval)
    }

    @Test func recoveryResumesInterruptedStepsAndLeavesWaitingRunsWaiting() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan)), .result(.plan(H.plan)))
        h.driver.script("build", .hang, H.done())

        let building = try h.startWithoutWaiting()
        try await waitUntil { h.driver.spawnCalls.count == 1 }
        let waiting = try await h.start(H.buildersOnly)
        #expect(try h.run(building).status == .running)
        #expect(try h.run(waiting).status == .waitingOnYou)

        let driver = ScriptedWorkflowDriver()
        driver.script("build", H.done("Reattached and finished"))
        driver.script(H.review, .hang)
        let engine = RunEngine(database: h.database, driver: driver)
        try engine.recover()
        try await waitUntil { driver.agentCalls.count == 1 }

        let interrupted = try #require(try h.steps(building).first { $0.stepId == "build" })
        #expect(interrupted.status == .interrupted)
        let resumed = try #require(driver.spawnCalls.first)
        #expect(resumed.step.start == .resume(interruptedRunStepID: try #require(interrupted.id)))
        #expect(resumed.step.isResuming)
        #expect(resumed.iteration == 1)
        #expect(resumed.plan == H.plan)
        #expect(try h.steps(building).filter { $0.stepId == "build" }.map(\.status) == [.interrupted, .succeeded])
        #expect(driver.agentCalls.first?.step.id == H.review)
        #expect(try h.run(waiting).status == .waitingOnYou)
        #expect(engine.waitingReason(runID: waiting)?.reason == .approval)
        #expect(Set(engine.activeRuns(projectID: try #require(h.project.id)).compactMap(\.id)) == [building, waiting])
        try await engine.cancel(try h.run(building))
        try await engine.cancel(try h.run(waiting))
    }

    @Test func runsKeepTheCrewTheyStartedWith() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan)))
        let id = try await h.start(H.reviewOnly)

        let fresh = RunEngine(database: h.database, driver: h.driver)
        #expect(try h.database.engineState(runId: id).crew == H.reviewOnly)
        #expect(fresh.pipeline(for: try h.run(id)).steps.map(\.id) == ["plan", "build", "checks", "gates", "check:reviewer", "approve", "merge"])
        try await h.engine.cancel(try h.run(id))
    }

    @Test func anOldRunWithAWorkflowSnapshotLoadsAndFinishes() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let task = try h.makeTask()
        let run = try h.database.insert(Run(
            projectId: task.projectId, taskId: try #require(task.id), workflow: "feature-delivery", workflowVersion: "1",
            currentStep: "review", status: .paused, startedAt: .now, title: "Refunds v2",
            workflowSnapshot: LegacyWorkflows.featureDelivery, endAction: "pull_request"
        ), state: RunEngineState(cursor: RunCursor(stepId: "review", iteration: 1)))
        let id = try #require(run.id)
        for stepId in ["plan", "build"] {
            _ = try h.database.insert(RunStep(runId: id, stepId: stepId, iteration: 1, status: .succeeded, outcome: StepOutcome.done, startedAt: .now))
        }

        let pipeline = h.engine.pipeline(for: run)
        #expect(pipeline.steps.map(\.id) == ["plan", "build", "review", "qa", "approve", "end"])
        #expect(pipeline.steps.map(\.kind) == [.plan, .build, .check, .check, .approve, .merge])
        let history = RunHistory(pipeline: pipeline, steps: try h.steps(id), agents: [])
        #expect(history.entries.map(\.stepId) == ["plan", "build"])

        h.driver.script("review", H.verdict(StepOutcome.approved))
        h.driver.script("qa", H.verdict(StepOutcome.passed))
        try h.engine.resume(run)
        await h.settle(id)
        #expect(try h.hold(id)?.reason == .approval)

        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        #expect(try h.run(id).status == .succeeded)
        #expect(try h.steps(id).map(\.stepId) == ["plan", "build", "review", "qa", "approve", "end"])
    }

    @Test func pauseInterruptsAndResumeReattaches() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .hang, H.done())
        h.driver.script(DeliveryPipeline.planID, .result(.plan(H.plan)))
        let id = try h.startWithoutWaiting(H.buildersOnly)
        try await waitUntil { h.driver.spawnCalls.count == 1 }

        try await h.engine.pause(try h.run(id))
        #expect(try h.run(id).status == .paused)
        #expect(try h.task(of: id).status == .waitingOnYou)
        #expect(try h.steps(id).map(\.status) == [.succeeded, .interrupted])
        #expect(!h.engine.isDriving(runID: id))

        try h.engine.resume(try h.run(id))
        await h.settle(id)
        let interrupted = try #require(try h.steps(id).first { $0.stepId == "build" }?.id)
        #expect(h.driver.spawnCalls.last?.step.start == .resume(interruptedRunStepID: interrupted))
        #expect(try h.hold(id)?.reason == .approval)
    }

    @Test func cancelStopsTheRunAndTheDriver() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .hang)
        h.driver.script(DeliveryPipeline.planID, .result(.plan(H.plan)))
        let id = try h.startWithoutWaiting()
        try await waitUntil { h.driver.spawnCalls.count == 1 }
        try h.database.createChatRequest(ChatRequest(projectId: try #require(h.project.id), runId: id, kind: .question, title: "Which currency?", createdAt: .now))

        try await h.engine.cancel(try h.run(id))

        let run = try h.run(id)
        #expect(run.status == .cancelled)
        #expect(run.endedAt != nil)
        #expect(try h.task(of: id).status == .incoming)
        #expect(h.driver.cancelledRuns == [id])
        #expect(try h.steps(id).map(\.status) == [.succeeded, .cancelled])
        #expect(try h.database.openChatRequests(projectId: try #require(h.project.id)).isEmpty)
        #expect(h.engine.activeRuns(projectID: try #require(h.project.id)).isEmpty)
        #expect(!h.engine.isDriving(runID: id))
        await #expect(throws: RunEngineError.self) { try await h.engine.cancel(try h.run(id)) }
    }

    @Test func finishFailureAsksAndRetries() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.failure(ScriptedFailure(message: "main is dirty")), .success(FinishResult(summary: "Merged", baseBranch: "main", mergedIntoBase: true))]

        let id = try await approved(h)
        #expect(try h.hold(id)?.stepId == "merge")
        #expect(try h.run(id).lastError == "main is dirty")

        try h.engine.retryStep(try h.run(id))
        await h.settle(id)
        #expect(try h.run(id).mergedAt != nil)
        #expect(try h.run(id).status == .succeeded)
        #expect(try h.steps(id).map(\.stepId) == ["plan", "build", "checks", "gates", "approve", "merge", "merge"])
    }

    @Test func aLeftInPlaceFinishRecordsTheDeliveryAndBaseBranches() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery-run-1/refunds", baseBranch: "main"))]

        let id = try await approved(h)

        let run = try h.run(id)
        #expect(run.status == .succeeded)
        #expect(run.deliveryBranch == "crew/delivery-run-1/refunds")
        #expect(run.baseBranch == "main")
        #expect(run.mergedAt == nil)
    }

    @Test func mergingADeliveredRunRecordsTheMergeOnce() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery", baseBranch: "main"))]
        let id = try await approved(h)

        try await h.engine.mergeDelivery(try h.run(id), method: .squash)

        let run = try h.run(id)
        #expect(h.driver.mergeCalls == [.squash])
        #expect(run.mergedAt != nil)
        #expect(run.outcome == "Merged crew/delivery into main.")
        #expect(run.status == .succeeded)
        await #expect(throws: RunEngineError.self) { try await h.engine.mergeDelivery(try h.run(id), method: .mergeCommit) }
        #expect(h.driver.mergeCalls == [.squash])
    }

    @Test func aFailedMergeLeavesTheRunUnchanged() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery", baseBranch: "main"))]
        h.driver.mergeReplies = [.failure(ScriptedFailure(message: "main is dirty"))]
        let id = try await approved(h)
        let before = try h.run(id)

        await #expect(throws: ScriptedFailure.self) { try await h.engine.mergeDelivery(before, method: .rebase) }

        #expect(try h.run(id) == before)
        #expect(h.driver.mergeCalls == [.rebase])
    }

    @Test func onlyFinishedDeliveredRunsCanBeMerged() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(summary: "Left in place"))]
        let id = try await approved(h)

        await #expect(throws: RunEngineError.self) { try await h.engine.mergeDelivery(try h.run(id), method: .mergeCommit) }
        #expect(h.driver.mergeCalls.isEmpty)
    }

    @Test func resolvingTheWrongHoldThrows() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", .hang)
        let id = try h.startWithoutWaiting()
        try await waitUntil { h.driver.spawnCalls.count == 1 }

        #expect(throws: RunEngineError.notWaiting(.approval)) { try h.engine.resolveApproval(try h.run(id), approved: true) }
        #expect(throws: RunEngineError.notWaiting(.loopLimit)) { try h.engine.resolveLoopLimit(try h.run(id), continueOnce: true) }
        #expect(throws: RunEngineError.self) { try h.engine.retryStep(try h.run(id)) }
        try await h.engine.cancel(try h.run(id))
    }

    @Test func pushingAMergedRunRecordsThePushOnce() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.pushReplies = [.success("Pushed main to origin · a41c9e2")]
        let id = try await approved(h)

        let summary = try await h.engine.push(try h.run(id))

        let run = try h.run(id)
        #expect(summary == "Pushed main to origin · a41c9e2")
        #expect(h.driver.pushCalls == [id])
        #expect(run.pushedAt != nil)
        #expect(run.status == .succeeded)
        await #expect(throws: RunEngineError.self) { try await h.engine.push(try h.run(id)) }
        #expect(h.driver.pushCalls == [id])
    }

    @Test func aFailedPushLeavesTheRunUnchanged() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.pushReplies = [.failure(ScriptedFailure(message: "shop has no origin remote to push main to."))]
        let id = try await approved(h)
        let before = try h.run(id)

        await #expect(throws: ScriptedFailure.self) { try await h.engine.push(before) }

        #expect(try h.run(id) == before)
    }

    private func approved(_ h: H) async throws -> Int64 {
        let id = try await h.startBuilding(H.buildersOnly)
        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        return id
    }

    static let qaOnly = PipelineCrew(checkers: [H.qa])

    @Test func aQAFailurePastItsRoundLimitGoesToThePilotWithoutACard() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("build", H.done(), H.done(), H.done(), H.done())
        let issue = ReviewIssue(description: "Refund total is off by one cent", file: "refunds.py", agent: "Dev 1")
        h.driver.script(H.test,
            H.verdict(StepOutcome.failed, "1"), H.verdict(StepOutcome.failed, "2"),
            H.verdict(StepOutcome.failed, "Totals still wrong", issues: [issue]), H.verdict(StepOutcome.passed))

        let id = try await owner.startBuilding(Self.qaOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .loopLimit && hold.handledBy == .pilot)
        #expect(try h.run(id).status == .waitingOnYou)
        #expect(try h.database.chatRequests(runId: id).isEmpty)
        #expect(try h.database.engineState(runId: id).pilotAttempts == [H.test: 1])
        let brief = try #require(owner.briefs.first?.brief)
        #expect(owner.briefs.count == 1)
        #expect(brief.contains("run \(id) “Refunds v2”") && brief.contains("stopped at “qa”") && brief.contains("loop limit"))
        #expect(brief.contains("Totals still wrong") && brief.contains("Refund total is off by one cent (Dev 1, refunds.py)"))
        #expect(brief.contains("mcp__saturn__resolve_run_hold") && brief.contains("`continue` or `fail`"))
        #expect(brief.contains("mcp__saturn__message_agent") && brief.contains("mcp__saturn__spawn_agent") && brief.contains("mcp__saturn__open_worktree"))
        #expect(brief.contains("mcp__saturn__ask_human"))

        try h.engine.resolvePilotHold(try h.run(id), action: .continue)
        await h.settle(id)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.database.engineState(runId: id).extraLoops[Pipeline.roundsKey] == 1)
    }

    @Test func aFailedStepGoesToThePilotAndItsRetryMatchesTheRetryButton() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("build", .failure("compiler exploded"), H.done())

        let id = try await owner.startBuilding(H.buildersOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .stepFailed && hold.handledBy == .pilot)
        #expect(hold.body == "compiler exploded Retry the step, or fail the run.")
        #expect(try h.database.chatRequests(runId: id).isEmpty)
        #expect(owner.briefs.first?.brief.contains("compiler exploded") == true)
        #expect(owner.briefs.first?.brief.contains("`retry` or `fail`") == true)

        try h.engine.resolvePilotHold(try h.run(id), action: .retry)
        await h.settle(id)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(h.driver.spawnCalls.map(\.step.attempt) == [1, 2])
        #expect(h.driver.spawnCalls.last?.step.start == .retry(previousRunStepID: try #require(hold.runStepId)))
    }

    @Test func aLoopLimitFailFromThePilotFailsTheRunLikeTheUser() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("build", H.done(), H.done(), H.done())
        h.driver.script(H.test, H.verdict(StepOutcome.failed, "1"), H.verdict(StepOutcome.failed, "2"), H.verdict(StepOutcome.failed, "3"))
        let id = try await owner.startBuilding(Self.qaOnly)
        #expect(throws: RunEngineError.self) { try h.engine.resolvePilotHold(try h.run(id), action: .retry) }

        try h.engine.resolvePilotHold(try h.run(id), action: .fail)

        #expect(try h.run(id).status == .failed)
        #expect(try h.run(id).lastError == "“qa” failed 3 rounds")
    }

    @Test func aMergeConflictTellsThePilotTheBranchAndFiles() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let driver = FinishFailingDriver(base: h.driver, error: WorkflowDriverError.mergeConflict(branch: "crew/builder-1/refunds", files: ["refunds.py", "totals.py"]))
        let owner = PilotInbox(h, engine: RunEngine(database: h.database, driver: driver))
        h.driver.script("build", H.done())

        let id = try await owner.approved(H.buildersOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.stepId == DeliveryPipeline.mergeID && hold.reason == .stepFailed && hold.handledBy == .pilot)
        let brief = try #require(owner.briefs.first?.brief)
        #expect(brief.contains("stopped at “Merge”"))
        #expect(brief.contains("Branch: crew/builder-1/refunds"))
        #expect(brief.contains("- refunds.py\n- totals.py"))
    }

    @Test func anUnsafeMergeGoesToThePilot() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let driver = FinishFailingDriver(base: h.driver, error: WorkflowDriverError.unsafeMerge("main has uncommitted changes."))
        let owner = PilotInbox(h, engine: RunEngine(database: h.database, driver: driver))
        h.driver.script("build", H.done())

        let id = try await owner.approved(H.buildersOnly)

        #expect(try h.hold(id)?.handledBy == .pilot)
        #expect(owner.briefs.first?.brief.contains("## Unsafe merge") == true)
        #expect(owner.briefs.first?.brief.contains("main has uncommitted changes.") == true)
    }

    @Test func theThirdHoldOnAStepGoesStraightToTheUser() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("build", .failure("boom 1"), .failure("boom 2"), .failure("boom 3"))
        let id = try await owner.startBuilding(H.buildersOnly)

        for _ in 0..<2 {
            #expect(try h.hold(id)?.handledBy == .pilot)
            try h.engine.resolvePilotHold(try h.run(id), action: .retry)
            await h.settle(id)
        }

        let hold = try #require(try h.hold(id))
        #expect(hold.handledBy == .user)
        #expect(owner.briefs.count == 2)
        let card = try #require(try h.database.chatRequests(runId: id).last)
        #expect(card.kind == .failure && card.title == "“Build the plan” failed" && card.id == hold.requestId)
        #expect(card.body.hasPrefix("boom 3 Retry the step, or fail the run."))
        #expect(card.body.contains("Pilot already tried to fix this step twice"))
        #expect(throws: RunEngineError.self) { try h.engine.resolvePilotHold(try h.run(id), action: .retry) }
    }

    @Test func escalatingPostsTheOriginalCardWithThePilotsQuestion() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("build", .failure("tests need a database"), H.done())
        let id = try await owner.startBuilding(H.buildersOnly)

        try h.engine.escalateToUser(try h.run(id), note: "Can I start Postgres locally?")

        let hold = try #require(try h.hold(id))
        #expect(hold.handledBy == .user)
        let card = try #require(try h.database.chatRequests(runId: id).last)
        #expect(card.kind == .failure && card.title == "“Build the plan” failed" && card.id == hold.requestId)
        #expect(card.body == "tests need a database Retry the step, or fail the run.\n\nThe Pilot asks: Can I start Postgres locally?")
        #expect(throws: RunEngineError.self) { try h.engine.escalateToUser(try h.run(id), note: nil) }

        try h.engine.resolveFailure(try h.run(id), retry: true)
        await h.settle(id)
        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.database.chatRequest(id: try #require(card.id))?.status == .answered)
    }

    @Test func aRunWithoutAChatOwnerStillAsksTheUser() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        var briefs: [String] = []
        h.engine.pilotShouldHandle = { _, _, brief in briefs.append(brief) }
        h.driver.script("build", .failure("nope"))

        let id = try await h.startBuilding(H.buildersOnly)

        #expect(try h.hold(id)?.handledBy == .user)
        #expect(try h.database.chatRequests(runId: id).map(\.kind) == [.failure])
        #expect(briefs.isEmpty)
    }

    @Test func approvalHoldsStayWithTheUserInAPilotChat() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", H.done())
        let id = try await owner.start(H.buildersOnly)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.hold(id)?.handledBy == .user)
        #expect(try h.database.chatRequests(runId: id).map(\.kind) == [.approval])
        #expect(owner.briefs.isEmpty)
        try await h.engine.cancel(try h.run(id))
    }

    @Test func aFailedManualMergeStillThrowsAndTellsThePilot() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let owner = PilotInbox(h)
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery", baseBranch: "main"))]
        h.driver.mergeReplies = [.failure(ScriptedFailure(message: "CONFLICT (content): Merge conflict in refunds.py"))]
        let id = try await owner.approved(H.buildersOnly)

        await #expect(throws: ScriptedFailure.self) { try await h.engine.mergeDelivery(try h.run(id), method: .squash) }

        #expect(owner.merges.map(\.error) == ["CONFLICT (content): Merge conflict in refunds.py"])
        #expect(owner.merges.first?.run.deliveryBranch == "crew/delivery")
        #expect(try h.run(id).mergedAt == nil)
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

    @Test func holdsSavedBeforePilotHandlingDecodeAsUserHolds() throws {
        let json = #"{"hold":{"reason":"step_failed","stepId":"build","message":"“build” failed"},"loopCounts":{}}"#
        let state = try JSONDecoder().decode(RunEngineState.self, from: Data(json.utf8))
        #expect(state.hold?.handledBy == .user)
        #expect(state.hold?.body == nil)
        #expect(state.pilotAttempts.isEmpty)
    }
}

@MainActor
final class PilotInbox {
    let harness: WorkflowHarness
    let engine: RunEngine
    var briefs: [(run: Run, hold: RunHold, brief: String)] = []
    var merges: [(run: Run, error: String)] = []

    init(_ harness: WorkflowHarness, engine: RunEngine? = nil) {
        self.harness = harness
        self.engine = engine ?? harness.engine
        self.engine.pilotShouldHandle = { [unowned self] run, hold, brief in briefs.append((run, hold, brief)) }
        self.engine.mergeFailed = { [unowned self] run, error in merges.append((run, error)) }
    }

    func start(_ crew: PipelineCrew) async throws -> Int64 {
        let task = try harness.makeTask()
        _ = try harness.database.insert(Agent(
            projectId: task.projectId, role: AgentKind.pilot.rawValue, name: "Pilot", status: .idle, readOnly: true, taskId: task.id, createdAt: .now, updatedAt: .now
        ))
        let run = try engine.start(task: task, project: harness.project, crew: crew)
        let id = try #require(run.id)
        await engine.waitUntilIdle(runID: id)
        return id
    }

    func startBuilding(_ crew: PipelineCrew) async throws -> Int64 {
        harness.driver.script(DeliveryPipeline.planID, .result(.plan(WorkflowHarness.plan)))
        return try await start(crew)
    }

    func approved(_ crew: PipelineCrew) async throws -> Int64 {
        let id = try await startBuilding(crew)
        try engine.resolveApproval(try harness.run(id), approved: true)
        await engine.waitUntilIdle(runID: id)
        return id
    }
}

@MainActor
final class FinishFailingDriver: WorkflowDriver {
    let base: ScriptedWorkflowDriver
    let error: any Error

    init(base: ScriptedWorkflowDriver, error: any Error) {
        self.base = base
        self.error = error
    }

    func runAgentStep(_ context: StepContext) async throws -> StepResult { try await base.runAgentStep(context) }
    func runSpawnStep(_ context: SpawnContext) async throws -> StepResult { try await base.runSpawnStep(context) }
    func runCheckStep(_ context: StepContext) async throws -> StepResult { try await base.runCheckStep(context) }
    func runGateStep(_ context: StepContext) async throws -> StepResult { try await base.runGateStep(context) }
    func diffInfo(_ run: Run) async -> DiffInfo { await base.diffInfo(run) }
    func finish(_ run: Run) async throws -> FinishResult { throw error }
    func cancel(_ run: Run) async { await base.cancel(run) }
    func mergeDelivery(_ run: Run, method: MergeMethod) async throws -> String { try await base.mergeDelivery(run, method: method) }
    func pushBase(_ run: Run) async throws -> String { try await base.pushBase(run) }
}
