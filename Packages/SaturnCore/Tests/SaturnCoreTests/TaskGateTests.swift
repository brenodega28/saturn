import Foundation
import Testing
@testable import SaturnCore

@Suite struct TaskGateTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func chat(kind: RequestKind = .chat) -> Chat {
        Chat(id: 1, projectId: 1, title: "Main", body: "", source: .chat, status: .running, kind: kind, createdAt: at(0), updatedAt: at(0))
    }

    func note(_ id: Int64, title: String?, _ minutes: Double) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: 1, kind: .note, text: "Task “Ship” needs your decision on gate findings — saturn://chat/5", title: title, createdAt: at(minutes))
    }

    let pipeline = DeliveryPipeline(steps: [PipelineStep(id: DeliveryPipeline.gatesID, kind: .gates, title: "Gates")])
    let hold = RunHold(reason: .gates, stepId: DeliveryPipeline.gatesID, runStepId: 30, message: "Gates need you")

    func run(_ status: RunStatus) -> Run {
        Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: status, startedAt: at(0), endedAt: status == .running || status == .waitingOnYou ? nil : at(3))
    }

    func timeline(_ run: Run, _ steps: [RunStep], hold: RunHold? = nil) -> RunTimeline {
        RunTimeline(run: run, pipeline: pipeline, steps: steps, hold: hold)
    }

    func gateStep(_ status: RunStepStatus, outcome: String? = nil) -> RunStep {
        RunStep(id: 30, runId: 7, stepId: DeliveryPipeline.gatesID, status: status, outcome: outcome, startedAt: at(1), endedAt: outcome.map { _ in at(2) })
    }

    func state(_ run: Run, _ steps: [RunStep], hold: RunHold? = nil) -> TaskGateState {
        TaskGateState.of(run: run, hold: hold, timeline: timeline(run, steps, hold: hold), stepId: 30)
    }

    @Test func gateDecisionTitlesRoundTrip() {
        let title = TaskReport.Title(taskId: 5, state: .gateDecision, runId: 7, stepId: 30)
        #expect(title.text == "task-report:5:gate-decision:7:30")
        #expect(TaskReport.Title.parse(title.text) == title)
        #expect(title.gate! == (7, 30))
        #expect(title.approval == nil)
        #expect(TaskReport.Title(taskId: 5, state: .readyToMerge, runId: 7, stepId: 30).gate == nil)
        #expect(TaskReport.Title.parse("task-report:5:gate-decision")?.gate == nil)
        #expect(TaskReport.Title.parse("task-report:5:gate-decision:7:x") == nil)
        #expect(TaskReport.Title(taskId: 5, state: .needsYou, runId: 7, stepId: 30).text == "task-report:5:needs-you")
        #expect(TaskReport.reportState(fromNoteTitle: title.text) == .gateDecision)
    }

    @Test func aNewGateStepIsNotARepeat() {
        let first = TaskReport.Title(taskId: 5, state: .gateDecision, runId: 7, stepId: 30)
        #expect(first.repeats(first))
        #expect(!TaskReport.Title(taskId: 5, state: .gateDecision, runId: 7, stepId: 44).repeats(first))
        #expect(!TaskReport.Title(taskId: 5, state: .needsYou).repeats(first))
    }

    @Test func aGatesHoldReportsAGateDecisionWithItsIds() {
        let held = ChatStage.Facts(latestRun: run(.waitingOnYou), hold: hold, openRequests: [.gate])
        #expect(TaskReport.report(taskId: 5, facts: held) == TaskReport.Title(taskId: 5, state: .gateDecision, runId: 7, stepId: 30))
        #expect(TaskReportState.gateDecision.rawValue == "gate-decision")
        #expect(TaskReportState.gateDecision.phrase == "needs your decision on gate findings")
        #expect(TaskReportState.gateDecision.wakesCommander)

        let failed = RunHold(reason: .stepFailed, stepId: "build", runStepId: 30, message: "Failed")
        #expect(TaskReport.report(taskId: 5, facts: ChatStage.Facts(latestRun: run(.waitingOnYou), hold: failed))?.text == "task-report:5:needs-you")
        let loop = RunHold(reason: .loopLimit, stepId: "build", runStepId: 30, message: "Loop")
        #expect(TaskReport.report(taskId: 5, facts: ChatStage.Facts(latestRun: run(.waitingOnYou), hold: loop))?.gate == nil)
        let noStep = RunHold(reason: .gates, stepId: DeliveryPipeline.gatesID, message: "Gates")
        #expect(TaskReport.report(taskId: 5, facts: ChatStage.Facts(latestRun: run(.waitingOnYou), hold: noStep))?.text == "task-report:5:needs-you")
    }

    @Test func aGateNoteIsFollowedByItsCardOnlyInMainChats() {
        let messages = [note(1, title: "task-report:5:gate-decision:7:30", 1), note(2, title: "task-report:5:gate-decision:7:44", 2), note(3, title: "task-report:5:needs-you", 3)]
        let main = RequestThread(task: chat(), messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [])
        #expect(main.items.map(\.id) == ["message-1", "task-gate-7-30", "message-2", "task-gate-7-44", "message-3"])
        #expect(main.items[1] == .taskGate(taskId: 5, runId: 7, stepId: 30))
        #expect(!main.items[1].isLive)

        let inTask = RequestThread(task: chat(kind: .task), messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [])
        #expect(inTask.items.map(\.id) == ["message-1", "message-2", "message-3"])
    }

    @Test func gateStateIsWaitingWhileTheStepIsHeld() {
        #expect(state(run(.waitingOnYou), [gateStep(.waitingOnYou)], hold: hold) == .waiting)
        #expect(state(run(.waitingOnYou), [], hold: hold) == .waiting)
    }

    @Test func gateStateIsAcceptedWhenTheRunContinued() {
        #expect(state(run(.running), [gateStep(.succeeded, outcome: StepOutcome.passed)]) == .accepted)
        let laterHold = RunHold(reason: .approval, stepId: "approve", runStepId: 31, message: "Approve")
        #expect(state(run(.waitingOnYou), [gateStep(.succeeded, outcome: StepOutcome.passed)], hold: laterHold) == .accepted)
    }

    @Test func gateStateIsSentBackWhenRoutedToTheAuthors() {
        #expect(state(run(.running), [gateStep(.succeeded, outcome: StepOutcome.changesRequested)]) == .sentBack)
        #expect(state(run(.cancelled), [gateStep(.succeeded, outcome: StepOutcome.changesRequested)]) == .sentBack)
    }

    @Test func aStoppedRunWithoutADecisionCountsAsAccepted() {
        #expect(state(run(.cancelled), [gateStep(.waitingOnYou)], hold: hold) == .accepted)
        #expect(state(run(.failed), []) == .accepted)
        #expect(state(run(.succeeded), [gateStep(.succeeded, outcome: StepOutcome.passed)]) == .accepted)
    }
}

@MainActor
@Suite(.serialized) struct TaskGateFlowTests {
    @Test func aGateHoldUnderACommanderTaskIsDecidedFromTheCommanderChat() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        try ProjectConfigLoader.write(ReviewPolicy(sizeGuard: ReviewPolicy.SizeGuard(maxLines: 1, maxFiles: 10)), repository: h.repo.root)
        try await h.repo.git.run(["add", ".saturn"], in: h.repo.root)
        try await h.repo.git.run(["commit", "-m", "Tiny size guard"], in: h.repo.root)
        try "".write(to: h.bin.appending(path: "touch-readme"), atomically: true, encoding: .utf8)
        let client = try await h.connectedClient()
        defer { client.stop() }

        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let database = h.host.database
        let main = try database.insert(Chat(projectId: project.id!, title: "Commander", body: "", source: .chat, status: .running, kind: .chat, createdAt: .now, updatedAt: .now))
        let task = try database.insert(Chat(
            projectId: project.id!, title: "Add alpha and beta", body: "Two files, please.", source: .chat, status: .incoming,
            kind: .task, parentChatId: main.id, createdAt: .now, updatedAt: .now
        ))
        let run = try await client.send(RunCommands.Start(chatID: task.id!))
        let runID = try #require(run.id)

        func hold() -> RunHold? { try? database.engineState(runId: runID).hold }
        func notes() -> [ChatMessage] { ((try? database.chatMessages(taskId: main.id!)) ?? []).filter { $0.title?.hasPrefix("task-report:") == true } }
        func gateCards() -> [RequestThread.Item] {
            RequestThread(task: main, messages: (try? database.chatMessages(taskId: main.id!)) ?? [], runs: [], timelines: [:], requests: [], heldRunIDs: [])
                .items.filter { if case .taskGate = $0 { true } else { false } }
        }
        func gateState(_ stepId: Int64) throws -> TaskGateState {
            let current = try #require(try database.run(id: runID))
            return TaskGateState.of(run: current, hold: hold(), timeline: try database.timeline(for: current, pipeline: database.pipeline(for: current)), stepId: stepId)
        }

        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .gates }
        let firstStep = try #require(hold()?.runStepId)
        try await waitUntil(timeout: .seconds(5)) { notes().contains { $0.title?.contains("gate-decision") == true } }
        #expect(notes().map(\.title) == ["task-report:\(task.id!):gate-decision:\(runID):\(firstStep)"])
        #expect(notes().first?.text == "Task “Add alpha and beta” needs your decision on gate findings — saturn://chat/\(task.id!)")
        #expect(gateCards() == [.taskGate(taskId: task.id!, runId: runID, stepId: firstStep)])
        #expect(gateCards().first?.id == "task-gate-\(runID)-\(firstStep)")
        #expect(try gateState(firstStep) == .waiting)

        try await client.send(RunCommands.ResolveGates(runID: runID, proceed: false, requestID: hold()?.requestId))
        #expect(try database.runStep(id: firstStep)?.outcome == StepOutcome.changesRequested)
        #expect(try gateState(firstStep) == .sentBack)
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .gates && hold()?.runStepId != firstStep }
        let secondStep = try #require(hold()?.runStepId)
        let stepIds = try database.runSteps(runId: runID).map(\.stepId)
        #expect(stepIds.filter { $0 == "build" }.count == 2)

        try await waitUntil(timeout: .seconds(5)) { gateCards().count == 2 }
        #expect(notes().map(\.title).filter { $0?.contains("gate-decision") == true } == [
            "task-report:\(task.id!):gate-decision:\(runID):\(firstStep)", "task-report:\(task.id!):gate-decision:\(runID):\(secondStep)",
        ])
        #expect(try gateState(secondStep) == .waiting)
        #expect(try gateState(firstStep) == .sentBack)

        try await client.send(RunCommands.ResolveGates(runID: runID, proceed: true, requestID: hold()?.requestId))
        #expect(try database.runStep(id: secondStep)?.outcome == StepOutcome.passed)
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .approval }
        #expect(try gateState(secondStep) == .accepted)
        #expect(try gateState(firstStep) == .sentBack)
        await h.cleanUp()
    }
}
