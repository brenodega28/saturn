import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct InfrastructureRetryTests {
    typealias H = WorkflowHarness

    static let qaOnly = PipelineCrew(checkers: [H.qa])
    static let noVerdict = RunDriverError.missingHandoff(agent: "QA", tool: HandoffTool.submitVerdict.qualifiedName)

    private func qaCalls(_ h: H) -> [StepContext] {
        h.driver.agentCalls.filter { $0.step.id == H.test }
    }

    @Test func aMissingVerdictRetriesTheCheckStepOnItsOwn() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.script(H.test, .error(Self.noVerdict), .error(RunDriverError.worktreeFailed("Directory not empty")), H.verdict(StepOutcome.passed))

        let id = try await h.startBuilding(Self.qaOnly)

        #expect(try h.hold(id)?.reason == .approval)
        let calls = qaCalls(h)
        #expect(calls.map(\.attempt) == [1, 2, 3])
        #expect(calls[1].start == .retry(previousRunStepID: calls[0].runStepID))
        #expect(calls[2].start == .retry(previousRunStepID: calls[1].runStepID))
        #expect(try h.database.engineState(runId: id).infraRetries.isEmpty)
        #expect(try h.database.chatRequests(runId: id).map(\.kind) == [HoldReason.approval.requestKind])
        let failed = try h.steps(id).filter { $0.stepId == H.test && $0.status == .failed }
        #expect(failed.count == 2)
        #expect(failed.first?.output?.contains(RunEngine.autoRetryNote(1)) == true)
    }

    @Test func theRetryCapStopsAtTwoThenRaisesTheFailureHold() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.script(H.test, .error(Self.noVerdict), .error(Self.noVerdict), .error(Self.noVerdict))

        let id = try await h.startBuilding(Self.qaOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .stepFailed && hold.stepId == H.test)
        #expect(hold.body?.contains("Saturn already retried this step 2 times.") == true)
        #expect(qaCalls(h).count == 3)
        #expect(try h.database.engineState(runId: id).infraRetries[H.test] == 2)
        #expect(try h.database.chatRequests(runId: id).count == 1)
    }

    @Test func anAgentCrashIsRetriedButAWorktreeErrorFromGitIsToo() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.script(H.test, .error(RunDriverError.agentFailed(agent: "QA", message: "exit 1")), .error(WorktreeError.alreadyExists(agent: "qa-run-1")), H.verdict(StepOutcome.passed))

        let id = try await h.startBuilding(Self.qaOnly)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(qaCalls(h).count == 3)
    }

    @Test func aFailingVerdictKeepsTodaysFlowWithoutAnAutomaticRetry() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done(), H.done())
        h.driver.script(H.test, H.verdict(StepOutcome.failed, "Refund total is wrong"), H.verdict(StepOutcome.passed))

        let id = try await h.startBuilding(Self.qaOnly)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(qaCalls(h).map(\.attempt) == [1, 1])
        #expect(qaCalls(h).allSatisfy { $0.start == .fresh })
        #expect(h.driver.spawnCalls.count == 2)
        #expect(try h.database.engineState(runId: id).infraRetries.isEmpty)
    }

    @Test func failingChecksAreNotRetriedAutomatically() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.script(DeliveryPipeline.checksID, .error(RunDriverError.checksFailed(rounds: 3, details: "swift test failed")))

        let id = try await h.startBuilding(Self.qaOnly)

        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .stepFailed && hold.stepId == DeliveryPipeline.checksID)
        #expect(hold.body?.contains("already retried") == false)
        #expect(h.driver.checkCalls.count == 1)
        #expect(try h.database.engineState(runId: id).infraRetries.isEmpty)
    }

    @Test func aBuilderStepIsNotRetriedAutomatically() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .error(RunDriverError.agentFailed(agent: "Dev 1", message: "exit 1")))

        let id = try await h.startBuilding(H.buildersOnly)

        #expect(try h.hold(id)?.reason == .stepFailed)
        #expect(h.driver.spawnCalls.count == 1)
    }

    @Test func thePilotRetriesAFailedRunThatHasNoHold() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", H.done())
        h.driver.script(H.test, .error(Self.noVerdict), .error(Self.noVerdict), .error(Self.noVerdict), H.verdict(StepOutcome.passed))
        let id = try await h.startBuilding(Self.qaOnly)
        try h.engine.resolveFailure(try h.run(id), retry: false)
        #expect(try h.run(id).status == .failed)
        #expect(try h.hold(id) == nil)

        #expect(throws: RunEngineError.self) { try h.engine.resolvePilotHold(try h.run(id), action: .fail) }
        try h.engine.resolvePilotHold(try h.run(id), action: .retry)
        await h.settle(id)

        #expect(try h.hold(id)?.reason == .approval)
        #expect(qaCalls(h).map(\.attempt) == [1, 2, 3, 4])
    }

    @Test func runEngineStateWithoutInfraRetriesStillDecodes() throws {
        let state = try JSONDecoder().decode(RunEngineState.self, from: Data(#"{"loopCounts":{}}"#.utf8))
        #expect(state.infraRetries.isEmpty)
        var updated = state
        updated.infraRetries["qa"] = 1
        let encoded = try JSONEncoder().encode(updated)
        #expect(try JSONDecoder().decode(RunEngineState.self, from: encoded).infraRetries == ["qa": 1])
    }
}
