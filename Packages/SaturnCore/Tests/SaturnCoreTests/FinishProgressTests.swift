import Foundation
import Testing
@testable import SaturnCore

@MainActor final class GatedMemoryUpdater: MemoryUpdating {
    var updatingAgentIDs: Set<Int64> = []
    private(set) var gate: CheckedContinuation<Void, Never>?

    func updateMemories(after run: Run) async {
        await withCheckedContinuation { gate = $0 }
    }

    func release() {
        gate?.resume()
        gate = nil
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

    @Test func approvingReportsEachPhaseAndQueuesWithoutWaitingForMemories() async throws {
        let harness = try await AgentHarness.make(mode: "workflow")
        defer { harness.cleanUp() }
        try ProjectConfigLoader.installDefaults(repository: harness.repo.root)
        try LegacyWorkflows.install(repository: harness.repo.root)
        let config = ProjectConfigLoader.load(repository: harness.repo.root)
        try await harness.repo.git.run(["add", ".saturn"], in: harness.repo.root)
        try await harness.repo.git.run(["commit", "-m", "Add Saturn config"], in: harness.repo.root)
        let fixture = try MergeQueueTests.Fixture(harness: harness)
        fixture.driver.pollInterval = .milliseconds(20)
        let memories = GatedMemoryUpdater()
        fixture.driver.memoryUpdater = memories
        var phases: [FinishPhase] = []
        fixture.driver.onFinishProgress = {
            let phase = fixture.driver.finishProgress.values.first?.phase
            if let phase, phases.last != phase { phases.append(phase) }
        }
        let now = Date()
        let task = try harness.database.insert(Chat(
            projectId: fixture.projectId, title: "Add gamma", body: "One file.", source: .chat, status: .incoming, kind: .task,
            parentChatId: fixture.mainChat.id, createdAt: now, updatedAt: now
        ))
        let project = try #require(try harness.database.project(id: fixture.projectId))
        let run = try fixture.engine.start(task: task, workflow: try #require(config.workflow("small-task")), project: project)
        try await waitUntil(timeout: .seconds(30)) { fixture.engine.holds[run.id!]?.reason == .approval }

        try fixture.engine.resolveApproval(run, approved: true)
        try await waitUntil(timeout: .seconds(30)) { memories.gate != nil && phases.last == .queued }
        #expect(phases == [.preparingDelivery, .queueing, .queued])

        memories.release()
        try await waitUntil(timeout: .seconds(30)) { (try? harness.database.run(id: run.id!))??.status == .succeeded }
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)
        await fixture.driver.backgroundWork(runId: run.id!)
        #expect(fixture.driver.finishProgress.isEmpty)
        #expect(try fixture.state(of: run) == .merged)
    }
}
