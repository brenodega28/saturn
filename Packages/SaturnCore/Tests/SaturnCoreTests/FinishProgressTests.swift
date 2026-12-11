import Foundation
import Testing
@testable import SaturnCore

@MainActor final class GatedMemoryUpdater: MemoryUpdating {
    var updatingAgentIDs: Set<Int64> = []
    private var gates: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { gates.count }

    func updateMemories(after run: Run) async {
        await withCheckedContinuation { gates.append($0) }
    }

    func release() {
        gates.forEach { $0.resume() }
        gates = []
    }
}

@MainActor
@Suite struct FinishProgressTests {
    func run(_ status: RunStatus, step: String = WorkflowDefinition.endStepID) -> Run {
        var run = Run(projectId: 1, taskId: 2, workflow: "small-task", currentStep: step, status: status, startedAt: Date(), title: "Add gamma", workflowSnapshot: "")
        run.id = 7
        return run
    }

    @Test func aRunAtTheEndStepIsPreparingUntilTheDriverReportsMore() {
        var live = LiveState()
        #expect(FinishProgress.shown(run: run(.running), hold: nil, live: live)?.phase == .preparingDelivery)
        live.finishProgress = [FinishProgress(runId: 7, phase: .queueing)]
        #expect(FinishProgress.shown(run: run(.running), hold: nil, live: live)?.label == "Adding to the merge queue…")
        #expect(FinishProgress.shown(run: run(.running, step: "build"), hold: nil, live: live) == nil)
    }

    @Test func aQueuedRunShowsItsPlaceInTheMergeQueue() {
        var live = LiveState()
        live.finishProgress = [FinishProgress(runId: 7, phase: .queued, position: 3)]
        #expect(FinishProgress.shown(run: run(.queuedToMerge), hold: nil, live: live)?.label == "Queued to merge (#3)")
    }

    @Test func aFailedFinishShowsTheReportedError() {
        var live = LiveState()
        live.finishProgress = [FinishProgress(runId: 7, phase: .failed, error: "Merge conflict in a.txt")]
        let hold = RunHold(reason: .stepFailed, stepId: WorkflowDefinition.endStepID, message: "End failed")
        let shown = FinishProgress.shown(run: run(.waitingOnYou), hold: hold, live: live)
        #expect(shown?.isFailed == true)
        #expect(shown?.label == "Merge conflict in a.txt")
        #expect(RunEngine.isFailedFinish(hold))
        #expect(FinishProgress.shown(run: run(.waitingOnYou), hold: RunHold(reason: .approval, stepId: "approve", message: "You approve"), live: live) == nil)
    }

    @Test func liveStateRoundTripsFinishProgress() throws {
        var live = LiveState()
        live.finishProgress = [FinishProgress(runId: 7, phase: .queued, position: 1)]
        let decoded = try JSONDecoder().decode(LiveState.self, from: try JSONEncoder().encode(live))
        #expect(decoded.finishProgress == live.finishProgress)
    }

    func makeWorkflowFixture(_ harness: AgentHarness) async throws -> (MergeQueueTests.Fixture, ProjectConfig, GatedMemoryUpdater) {
        try ProjectConfigLoader.installDefaults(repository: harness.repo.root)
        try LegacyWorkflows.install(repository: harness.repo.root)
        let config = ProjectConfigLoader.load(repository: harness.repo.root)
        try await harness.repo.git.run(["add", ".saturn"], in: harness.repo.root)
        try await harness.repo.git.run(["commit", "-m", "Add Saturn config"], in: harness.repo.root)
        let fixture = try MergeQueueTests.Fixture(harness: harness)
        fixture.driver.pollInterval = .milliseconds(20)
        let memories = GatedMemoryUpdater()
        fixture.driver.memoryUpdater = memories
        return (fixture, config, memories)
    }

    func startRun(_ title: String, fixture: MergeQueueTests.Fixture, config: ProjectConfig) throws -> Run {
        let now = Date()
        let task = try fixture.harness.database.insert(Chat(
            projectId: fixture.projectId, title: title, body: "One file.", source: .chat, status: .incoming, kind: .task,
            parentChatId: fixture.mainChat.id, createdAt: now, updatedAt: now
        ))
        let project = try #require(try fixture.harness.database.project(id: fixture.projectId))
        return try fixture.engine.start(task: task, workflow: try #require(config.workflow("small-task")), project: project)
    }

    @Test func aSlowMemoryUpdateDoesNotHoldBackTheNextMergeInTheQueue() async throws {
        let harness = try await AgentHarness.make(mode: "workflow")
        defer { harness.cleanUp() }
        let (fixture, config, memories) = try await makeWorkflowFixture(harness)
        let first = try startRun("Add gamma", fixture: fixture, config: config)
        try await waitUntil(timeout: .seconds(60)) { fixture.engine.holds[first.id!]?.reason == .approval }
        try fixture.engine.resolveApproval(first, approved: true)
        try await waitUntil(timeout: .seconds(60)) { (try? harness.database.run(id: first.id!))??.status == .succeeded }

        let second = try startRun("Add delta", fixture: fixture, config: config)
        try await waitUntil(timeout: .seconds(60)) { fixture.engine.holds[second.id!]?.reason == .approval }
        try fixture.engine.resolveApproval(second, approved: true)
        try await waitUntil(timeout: .seconds(60)) { (try? harness.database.run(id: second.id!))??.status == .succeeded }
        #expect(memories.waiting == 2)
        #expect(try fixture.state(of: first) == .merged)
        #expect(try fixture.state(of: second) == .merged)
        #expect(try await !harness.repo.manager.list().isEmpty)

        memories.release()
        await fixture.driver.backgroundWork(runId: first.id!)
        await fixture.driver.backgroundWork(runId: second.id!)
        #expect(try await harness.repo.manager.list().isEmpty)
    }

    @Test func approvingReportsEachPhaseAndQueuesWithoutWaitingForMemories() async throws {
        let harness = try await AgentHarness.make(mode: "workflow")
        defer { harness.cleanUp() }
        let (fixture, config, memories) = try await makeWorkflowFixture(harness)
        var phases: [FinishPhase] = []
        fixture.driver.onFinishProgress = {
            let phase = fixture.driver.finishProgress.values.first?.phase
            if let phase, phases.last != phase { phases.append(phase) }
        }
        let run = try startRun("Add gamma", fixture: fixture, config: config)
        try await waitUntil(timeout: .seconds(30)) { fixture.engine.holds[run.id!]?.reason == .approval }

        try fixture.engine.resolveApproval(run, approved: true)
        try await waitUntil(timeout: .seconds(30)) { memories.waiting == 1 && phases.last == .queued }
        #expect(phases == [.preparingDelivery, .queueing, .queued])

        memories.release()
        try await waitUntil(timeout: .seconds(30)) { (try? harness.database.run(id: run.id!))??.status == .succeeded }
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)
        await fixture.driver.backgroundWork(runId: run.id!)
        #expect(fixture.driver.finishProgress.isEmpty)
        #expect(try fixture.state(of: run) == .merged)
    }
}
