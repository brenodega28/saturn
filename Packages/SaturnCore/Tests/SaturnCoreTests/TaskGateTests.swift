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

    let hold = RunHold(reason: .gates, stepId: DeliveryPipeline.gatesID, runStepId: 30, message: "Gates need you")

    func run(_ status: RunStatus) -> Run {
        Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: status, startedAt: at(0), endedAt: status == .running || status == .waitingOnYou ? nil : at(3))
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
        #expect(!TaskReportState.gateDecision.wakesCommander)

        let failed = RunHold(reason: .stepFailed, stepId: "build", runStepId: 30, message: "Failed")
        #expect(TaskReport.report(taskId: 5, facts: ChatStage.Facts(latestRun: run(.waitingOnYou), hold: failed))?.text == "task-report:5:needs-you")
        let loop = RunHold(reason: .loopLimit, stepId: "build", runStepId: 30, message: "Loop")
        #expect(TaskReport.report(taskId: 5, facts: ChatStage.Facts(latestRun: run(.waitingOnYou), hold: loop))?.gate == nil)
        let noStep = RunHold(reason: .gates, stepId: DeliveryPipeline.gatesID, message: "Gates")
        #expect(TaskReport.report(taskId: 5, facts: ChatStage.Facts(latestRun: run(.waitingOnYou), hold: noStep))?.text == "task-report:5:needs-you")
    }

    @Test func aGateNoteStaysAPlainNote() {
        let messages = [note(1, title: "task-report:5:gate-decision:7:30", 1), note(2, title: "task-report:5:needs-you", 3)]
        for kind in [RequestKind.chat, .task] {
            let thread = RequestThread(task: chat(kind: kind), messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [])
            #expect(thread.items.map(\.id) == ["message-1", "message-2"])
        }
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
        func mainThread() -> RequestThread {
            RequestThread(
                task: main, messages: (try? database.chatMessages(taskId: main.id!)) ?? [], runs: [], timelines: [:], requests: [], heldRunIDs: [],
                childTasks: database.childTaskCards(ownerChatId: main.id!)
            )
        }
        func gateCards() -> [String] { mainThread().items.filter(\.isLive).map(\.id) }
        func taskHolds() -> [String] {
            let runs = (try? database.runs(taskId: task.id!)) ?? []
            return RequestThread(task: task, messages: [], runs: runs, timelines: database.runTimelines(runs), requests: [], heldRunIDs: database.heldRunIDs(runs))
                .items.filter(\.isLive).map(\.id)
        }

        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .gates }
        let firstStep = try #require(hold()?.runStepId)
        try await waitUntil(timeout: .seconds(5)) { notes().contains { $0.title?.contains("gate-decision") == true } }
        #expect(notes().map(\.title) == ["task-report:\(task.id!):gate-decision:\(runID):\(firstStep)"])
        #expect(notes().first?.text == "Task “Add alpha and beta” needs your decision on gate findings — saturn://chat/\(task.id!)")
        #expect(gateCards() == ["task-\(task.id!)-hold-\(runID)"])
        #expect(taskHolds() == ["hold-\(runID)"])
        guard case .taskCard(let mirrored, .hold(let heldRun)) = try #require(mainThread().items.last) else { Issue.record("No mirrored hold"); return }
        #expect(mirrored.id == task.id && heldRun.id == runID)

        try await client.send(RunCommands.ResolveGates(runID: runID, proceed: false, requestID: hold()?.requestId))
        #expect(try database.runStep(id: firstStep)?.outcome == StepOutcome.changesRequested)
        try await waitUntil(timeout: .seconds(5)) { gateCards().isEmpty && taskHolds().isEmpty }
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .gates && hold()?.runStepId != firstStep }
        let secondStep = try #require(hold()?.runStepId)
        let stepIds = try database.runSteps(runId: runID).map(\.stepId)
        #expect(stepIds.filter { $0 == "build" }.count == 2)

        try await waitUntil(timeout: .seconds(5)) { gateCards().count == 1 && notes().count == 2 }
        #expect(notes().map(\.title).filter { $0?.contains("gate-decision") == true } == [
            "task-report:\(task.id!):gate-decision:\(runID):\(firstStep)", "task-report:\(task.id!):gate-decision:\(runID):\(secondStep)",
        ])

        try await client.send(RunCommands.ResolveGates(runID: runID, proceed: true, requestID: hold()?.requestId))
        #expect(try database.runStep(id: secondStep)?.outcome == StepOutcome.passed)
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .approval }
        try await waitUntil(timeout: .seconds(5)) { gateCards() == ["task-\(task.id!)-hold-\(runID)"] }
        await h.cleanUp()
    }
}
