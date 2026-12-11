import Foundation
import Testing
@testable import SaturnCore

@MainActor struct RunGraphLayoutTests {
    typealias H = WorkflowHarness

    static let pipeline = DeliveryPipeline(crew: H.crew)

    static func run(currentStep: String?, status: RunStatus) -> Run {
        Run(id: 1, projectId: 1, taskId: 1, currentStep: currentStep, status: status, startedAt: .now)
    }

    static func step(_ id: Int64, _ stepId: String, iteration: Int = 1, status: RunStepStatus = .succeeded, outcome: String? = nil) -> RunStep {
        RunStep(id: id, runId: 1, stepId: stepId, iteration: iteration, status: status, outcome: outcome, startedAt: Date(timeIntervalSince1970: Double(id)))
    }

    @Test func nodesFollowThePipelineInOneColumn() {
        let graph = RunGraph(pipeline: Self.pipeline, run: Self.run(currentStep: "plan", status: .running), steps: [], hold: nil)
        #expect(graph.nodes.map(\.id) == ["plan", "build", "checks", "gates", H.review, H.test, "approve", "merge"])
        #expect(graph.nodes.map(\.layer) == [0, 1, 2, 3, 4, 5, 6, 7])
        #expect(graph.nodes.map(\.column) == [0, 0, 0, 0, 0, 0, 0, 0])
        #expect(graph.layerCount == 8)
        #expect(graph.columnCount == 1)
        #expect(graph.node("merge")?.isEnd == true)
        #expect(graph.node(H.review)?.title == "reviewer")
    }

    @Test func checksAndApprovalLoopBackToBuild() {
        let graph = RunGraph(pipeline: Self.pipeline, run: Self.run(currentStep: nil, status: .pending), steps: [], hold: nil)
        let byID = Dictionary(uniqueKeysWithValues: graph.edges.map { ($0.id, $0) })
        #expect(Set(graph.edges.map(\.id)) == [
            "plan|next|build", "build|next|checks", "checks|passed|gates", "gates|passed|\(H.review)", "\(H.review)|approved|\(H.test)", "\(H.test)|passed|approve", "approve|approved|merge",
            "gates|changes_requested|build", "\(H.review)|changes_requested|build", "\(H.test)|failed|build", "approve|changes_requested|build",
        ])
        #expect(byID["\(H.review)|changes_requested|build"]?.isLoopBack == true)
        #expect(byID["\(H.review)|changes_requested|build"]?.maxLoops == Pipeline.maxRounds)
        #expect(byID["\(H.review)|changes_requested|build"]?.label == "Changes requested")
        #expect(byID["approve|changes_requested|build"]?.maxLoops == nil)
        #expect(byID["approve|approved|merge"]?.isLoopBack == false)
        #expect(byID["plan|next|build"]?.label == nil)
    }

    @Test func aBuildersOnlyPipelineGoesFromBuildToApprove() {
        let graph = RunGraph(pipeline: DeliveryPipeline(crew: H.buildersOnly), run: Self.run(currentStep: "build", status: .running), steps: [], hold: nil)
        #expect(graph.nodes.map(\.id) == ["plan", "build", "checks", "gates", "approve", "merge"])
        #expect(graph.edges.map(\.id) == ["plan|next|build", "build|next|checks", "checks|passed|gates", "gates|passed|approve", "gates|changes_requested|build", "approve|approved|merge", "approve|changes_requested|build"])
    }

    @Test func takenEdgesAndVisitsCountLoopsButNotRetries() {
        let steps = [
            Self.step(1, "plan", outcome: "done"),
            Self.step(2, "build", status: .failed),
            Self.step(3, "build", outcome: "done"),
            Self.step(4, "checks", outcome: "passed"),
            Self.step(5, "gates", outcome: "passed"),
            Self.step(6, H.review, outcome: "changes_requested"),
            Self.step(7, "build", iteration: 2, outcome: "done"),
            Self.step(8, "checks", iteration: 2, outcome: "passed"),
            Self.step(9, "gates", iteration: 2, outcome: "passed"),
            Self.step(10, H.review, iteration: 2, outcome: "approved"),
            Self.step(11, H.test, status: .running),
        ]
        let graph = RunGraph(pipeline: Self.pipeline, run: Self.run(currentStep: H.test, status: .running), steps: steps, hold: nil)
        let taken = Dictionary(uniqueKeysWithValues: graph.edges.map { ($0.id, $0.timesTaken) })
        #expect(taken["plan|next|build"] == 1)
        #expect(taken["build|next|checks"] == 2)
        #expect(taken["\(H.review)|changes_requested|build"] == 1)
        #expect(taken["\(H.review)|approved|\(H.test)"] == 1)
        #expect(taken["approve|approved|merge"] == 0)
        #expect(graph.node("build")?.visits == 2)
        #expect(graph.node(H.review)?.visits == 2)
        #expect(graph.node("merge")?.visits == 0)
        #expect(graph.node(H.test)?.state == .running)
        #expect(graph.node("plan")?.state == .visited)
        #expect(graph.node("merge")?.state == .upcoming)
        #expect(RunGraph.transitions(steps).count == 9)
    }

    @Test func liveNodeStateFollowsTheRunAndItsHold() {
        let current = "build"
        func state(_ status: RunStatus, _ hold: RunHold? = nil) -> RunGraph.NodeState? {
            RunGraph(pipeline: Self.pipeline, run: Self.run(currentStep: current, status: status), steps: [], hold: hold).node(current)?.state
        }
        #expect(state(.running) == .running)
        #expect(state(.waitingOnYou, RunHold(reason: .approval, stepId: current, message: "")) == .waiting)
        #expect(state(.waitingOnYou, RunHold(reason: .timedOut, stepId: current, message: "")) == .failed)
        #expect(state(.paused) == .paused)
        #expect(state(.interrupted) == .paused)
        #expect(state(.failed) == .failed)
        #expect(state(.cancelled) == .upcoming)
    }
}

@MainActor struct RunHistoryGroupingTests {
    typealias S = RunGraphLayoutTests
    typealias H = WorkflowHarness

    @Test func retriesOfTheSameIterationGroupIntoOneEntry() {
        let steps = [
            S.step(1, "plan", outcome: "done"),
            S.step(2, "build", status: .interrupted),
            S.step(3, "build", status: .failed),
            S.step(4, "build", outcome: "done"),
            S.step(5, H.review, outcome: "changes_requested"),
            S.step(6, "build", iteration: 2, status: .running),
        ]
        let groups = RunHistory.group(steps)
        #expect(groups.map { $0.compactMap(\.id) } == [[1], [2, 3, 4], [5], [6]])

        let history = RunHistory(pipeline: S.pipeline, steps: steps)
        #expect(history.entries.map(\.id) == [1, 2, 5, 6])
        #expect(history.entries[1].attempts.map(\.number) == [1, 2, 3])
        #expect(history.entries[1].attempts.map(\.status) == [.interrupted, .failed, .succeeded])
        #expect(history.entries[1].status == .succeeded)
        #expect(history.entries[3].status == .running)
        #expect(history.entries[3].endedAt == nil)
    }

    @Test func hopsNameWhereEachStepWentAndNumberTheRounds() {
        let steps = [
            S.step(1, "plan", outcome: "done"),
            S.step(2, "build", outcome: "done"),
            S.step(3, "checks", outcome: "passed"),
            S.step(4, "gates", outcome: "passed"),
            S.step(5, H.review, outcome: "changes_requested"),
            S.step(6, "build", iteration: 2, outcome: "done"),
            S.step(7, "checks", iteration: 2, outcome: "passed"),
            S.step(8, "gates", iteration: 2, outcome: "passed"),
            S.step(9, H.review, iteration: 2, outcome: "changes_requested"),
            S.step(10, "build", iteration: 3, status: .failed),
        ]
        let history = RunHistory(pipeline: S.pipeline, steps: steps)
        #expect(history.entries.map { $0.hop?.to } == ["build", "checks", "gates", H.review, "build", "checks", "gates", H.review, "build", nil])
        #expect(history.entries[0].hop?.isLoopBack == false)
        #expect(history.entries[4].hop?.loopNumber == 1)
        #expect(history.entries[8].hop?.loopNumber == 2)
        #expect(history.entries[8].hop?.maxLoops == Pipeline.maxRounds)
        #expect(history.entries[8].hop?.toTitle == "Build the plan")
        #expect(history.loops.count == 2)
    }

    @Test func durationUsesTheFirstStartAndTheLastEnd() {
        var first = S.step(1, "build", status: .failed)
        first.endedAt = Date(timeIntervalSince1970: 10)
        var second = S.step(2, "build")
        second.startedAt = Date(timeIntervalSince1970: 20)
        second.endedAt = Date(timeIntervalSince1970: 61)
        second.costUSD = 0.25
        first.costUSD = 0.5
        let entry = RunHistory(pipeline: S.pipeline, steps: [first, second]).entries[0]
        #expect(entry.duration(now: .now) == 60)
        #expect(entry.costUSD == 0.75)
    }

    @Test func anOldRunsSnapshotStillRendersItsHistory() throws {
        let pipeline = try #require(DeliveryPipeline.legacy(snapshot: LegacyWorkflows.featureDelivery))
        let steps = [
            S.step(1, "plan", outcome: "done"),
            S.step(2, "build", outcome: "done"),
            S.step(3, "review", outcome: "changes_requested"),
            S.step(4, "build", iteration: 2, outcome: "done"),
            S.step(5, "review", iteration: 2, outcome: "approved"),
            S.step(6, "qa", outcome: "passed"),
            S.step(7, "approve", outcome: "approved"),
            S.step(8, "end", outcome: "done"),
        ]
        let history = RunHistory(pipeline: pipeline, steps: steps)
        #expect(history.entries.map(\.stepId) == ["plan", "build", "review", "build", "review", "qa", "approve", "end"])
        #expect(history.entries[2].hop?.isLoopBack == true)
        #expect(history.entries[7].title == "Merge")
        #expect(history.loops.count == 1)
    }
}

@MainActor @Suite(.serialized) struct RunDetailEngineTests {
    typealias H = WorkflowHarness

    @Test func aLoopingRunShowsVisitsLoopsHandoffsAndAgents() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan, costUSD: 0.5)))
        h.driver.script("build", H.done("Built v1", cost: 1), H.done("Fixed rounding", cost: 0.75))
        h.driver.script(H.review,
            H.verdict(StepOutcome.changesRequested, "Rounding is wrong", issues: [ReviewIssue(description: "Use cents", file: "refunds.py")]),
            H.verdict(StepOutcome.approved, "Looks good"))
        h.driver.script(H.test, H.verdict(StepOutcome.passed, "All green"))
        let id = try await h.start()
        await h.settle(id)

        let run = try h.run(id)
        let pipeline = h.engine.pipeline(for: run)
        let steps = try h.steps(id)
        let projectID = try #require(h.project.id)
        let buildStepIDs = steps.filter { $0.stepId == "build" }.compactMap(\.id)
        let dev = try h.database.insert(Agent(
            projectId: projectID, runId: id, role: "builder", name: "Dev 1", status: .idle,
            runStepId: buildStepIDs.first, createdAt: .now, updatedAt: .now
        ))
        _ = try h.database.insert(Agent(projectId: projectID, runId: id, role: "qa-tester", name: "QA", status: .idle, createdAt: .now, updatedAt: .now))

        let graph = RunGraph(pipeline: pipeline, run: run, steps: steps, hold: try h.hold(id))
        #expect(graph.node("build")?.visits == 2)
        #expect(graph.node(H.review)?.visits == 2)
        #expect(graph.node("approve")?.state == .waiting)
        #expect(graph.node(H.test)?.state == .visited)
        let taken = Dictionary(uniqueKeysWithValues: graph.edges.map { ($0.id, $0.timesTaken) })
        #expect(taken["\(H.review)|changes_requested|build"] == 1)
        #expect(taken["\(H.review)|approved|\(H.test)"] == 1)
        #expect(taken["build|next|checks"] == 2)
        #expect(taken["plan|next|build"] == 1)

        let history = RunHistory(pipeline: pipeline, steps: steps, agents: try h.database.agents(inRun: id))
        #expect(history.entries.map(\.stepId) == ["plan", "build", "checks", "gates", H.review, "build", "checks", "gates", H.review, H.test, "approve"])
        #expect(history.entries[0].handoff.plan == H.plan)
        #expect(history.entries[1].handoff.result == "Built v1")
        #expect(history.entries[1].agentIDs == [try #require(dev.id)])
        #expect(history.entries[4].handoff.verdict?.outcome == StepOutcome.changesRequested)
        #expect(history.entries[4].issues.first?.file == "refunds.py")
        #expect(history.entries[4].hop?.isLoopBack == true)
        #expect(history.entries[4].hop?.loopNumber == 1)
        #expect(history.entries[4].hop?.maxLoops == Pipeline.maxRounds)
        #expect(history.entries[5].feedback?.summary == "Rounding is wrong")
        #expect(history.entries[5].iteration == 2)
        #expect(history.entries[8].hop?.toTitle == "qa")
        #expect(history.entries[10].status == .waitingOnYou)
        #expect(history.loops.count == 1)
        #expect(history.entries.reduce(0) { $0 + $1.costUSD } == run.costUSD)
    }

    @Test func aRetriedFailedStepIsOneEntryWithTwoAttempts() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", .failure("Tests crashed"), H.done("Built it"))
        h.driver.script(H.review, .hang)
        let id = try await h.start(H.reviewOnly)
        let failedGraph = RunGraph(pipeline: h.engine.pipeline(for: try h.run(id)), run: try h.run(id), steps: try h.steps(id), hold: try h.hold(id))
        #expect(failedGraph.node("build")?.state == .failed)

        try h.engine.retryStep(try h.run(id))
        for _ in 0..<500 where try h.steps(id).last?.stepId != H.review {
            try await Task.sleep(for: .milliseconds(10))
        }
        let run = try h.run(id)
        let pipeline = h.engine.pipeline(for: run)
        let history = RunHistory(pipeline: pipeline, steps: try h.steps(id))
        #expect(history.entries.map(\.stepId) == ["plan", "build", "checks", "gates", H.review])
        #expect(history.entries[1].attempts.map(\.status) == [.failed, .succeeded])
        #expect(history.entries[1].attempts.first?.summary == "Tests crashed")
        #expect(history.entries[1].hop?.to == "checks")
        let graph = RunGraph(pipeline: pipeline, run: run, steps: try h.steps(id), hold: nil)
        #expect(graph.node("build")?.visits == 1)
        #expect(graph.node(H.review)?.state == .running)
        try await h.engine.cancel(run)
    }
}
