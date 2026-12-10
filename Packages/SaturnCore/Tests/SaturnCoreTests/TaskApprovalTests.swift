import Foundation
import Testing
@testable import SaturnCore

@Suite struct TaskApprovalTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func chat(kind: RequestKind = .chat, closeReason: RequestCloseReason? = nil) -> Chat {
        var chat = Chat(id: 1, projectId: 1, title: "Main", body: "", source: .chat, status: .running, kind: kind, createdAt: at(0), updatedAt: at(0))
        chat.closeReason = closeReason
        return chat
    }

    func note(_ id: Int64, title: String?, _ minutes: Double) -> LeadMessage {
        LeadMessage(id: id, projectId: 1, taskId: 1, kind: .note, text: "Task “Ship” is ready to merge — saturn://chat/5", title: title, createdAt: at(minutes))
    }

    let workflow = WorkflowDefinition(id: "w", name: "W", steps: [WorkflowStep(id: "approve", type: .approval)])

    func timeline(_ run: Run, _ steps: [RunStep], hold: RunHold? = nil) -> RunTimeline {
        RunTimeline(run: run, workflow: workflow, steps: steps, hold: hold)
    }

    func approvalStep(_ status: RunStepStatus, outcome: String? = nil) -> RunStep {
        RunStep(id: 30, runId: 7, stepId: "approve", status: status, outcome: outcome, startedAt: at(1), endedAt: outcome.map { _ in at(2) })
    }

    let hold = RunHold(reason: .approval, stepId: "approve", runStepId: 30, message: "You approve")

    @Test func noteTitlesRoundTripInBothFormats() {
        let new = TaskReport.Title(taskId: 5, state: .readyToMerge, runId: 7, stepId: 30)
        #expect(new.text == "task-report:5:ready-to-merge:7:30")
        #expect(TaskReport.Title.parse(new.text) == new)

        let old = TaskReport.Title.parse("task-report:5:ready-to-merge")
        #expect(old == TaskReport.Title(taskId: 5, state: .readyToMerge))
        #expect(old?.approval == nil)
        #expect(TaskReport.Title.parse("task-report:5:finished")?.state == .finished)
        #expect(TaskReport.Title(taskId: 5, state: .finished, runId: 7, stepId: 30).text == "task-report:5:finished")
        #expect(TaskReport.Title.parse("task-report:5:ready-to-merge:x:30") == nil)
        #expect(TaskReport.Title.parse("something:5:finished") == nil)
    }

    @Test func aNewApprovalStepIsNotARepeat() {
        let first = TaskReport.Title(taskId: 5, state: .readyToMerge, runId: 7, stepId: 30)
        let second = TaskReport.Title(taskId: 5, state: .readyToMerge, runId: 7, stepId: 44)
        #expect(first.repeats(first))
        #expect(!second.repeats(first))
        #expect(second.repeats(TaskReport.Title(taskId: 5, state: .readyToMerge)))
        #expect(!TaskReport.Title(taskId: 5, state: .finished).repeats(first))
    }

    @Test func aReadyToMergeNoteWithIdsIsFollowedByItsApprovalCard() {
        let thread = RequestThread(
            task: chat(), messages: [note(1, title: "task-report:5:ready-to-merge:7:30", 1), note(2, title: nil, 2)],
            runs: [], timelines: [:], requests: [], heldRunIDs: []
        )
        #expect(thread.items.map(\.id) == ["message-1", "task-approval-7-30", "message-2"])
        #expect(thread.items[1] == .taskApproval(taskId: 5, runId: 7, stepId: 30))
    }

    @Test func oldNotesAndTaskChatsGetNoCard() {
        let old = RequestThread(task: chat(), messages: [note(1, title: "task-report:5:ready-to-merge", 1)], runs: [], timelines: [:], requests: [], heldRunIDs: [])
        #expect(old.items.map(\.id) == ["message-1"])
        let inTask = RequestThread(
            task: chat(kind: .task), messages: [note(1, title: "task-report:5:ready-to-merge:7:30", 1)], runs: [], timelines: [:], requests: [], heldRunIDs: []
        )
        #expect(inTask.items.map(\.id) == ["message-1"])
    }

    @Test func twoApprovalsShowTwoCardsAndArchivedChatsKeepThem() {
        let messages = [note(1, title: "task-report:5:ready-to-merge:7:30", 1), note(2, title: "task-report:5:ready-to-merge:8:51", 5)]
        let thread = RequestThread(task: chat(closeReason: .archived), messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [])
        #expect(thread.items.map(\.id) == ["message-1", "task-approval-7-30", "message-2", "task-approval-8-51"])
    }

    @Test func approvalStateIsWaitingWhileTheStepIsHeld() {
        let run = Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: .waitingOnYou, startedAt: at(0))
        #expect(TaskApprovalState.of(run: run, hold: hold, timeline: timeline(run, [approvalStep(.waitingOnYou)], hold: hold), stepId: 30) == .waiting)
    }

    @Test func approvalStateIsApprovedAndMergedWhenTheRunSucceeds() {
        let run = Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: .succeeded, startedAt: at(0), endedAt: at(3))
        let finish = RunStep(id: 31, runId: 7, stepId: WorkflowDefinition.endStepID, status: .succeeded, outcome: "done", startedAt: at(2), endedAt: at(3))
        let steps = [approvalStep(.succeeded, outcome: StepOutcome.approved), finish]
        #expect(TaskApprovalState.of(run: run, hold: nil, timeline: timeline(run, steps), stepId: 30) == .approved(merged: true, error: nil))
    }

    @Test func approvalStateShowsAMergeFailureWithItsError() {
        var run = Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: .waitingOnYou, startedAt: at(0))
        run.lastError = "Merge conflict"
        let finish = RunStep(id: 31, runId: 7, stepId: WorkflowDefinition.endStepID, status: .failed, output: #"{"summary":"Merge conflict in a.swift"}"#, startedAt: at(2), endedAt: at(3))
        let failedHold = RunHold(reason: .stepFailed, stepId: WorkflowDefinition.endStepID, runStepId: 31, message: "“Finish” failed")
        let steps = [approvalStep(.succeeded, outcome: StepOutcome.approved), finish]
        #expect(TaskApprovalState.of(run: run, hold: failedHold, timeline: timeline(run, steps, hold: failedHold), stepId: 30) == .approved(merged: false, error: "Merge conflict in a.swift"))

        run.status = .failed
        #expect(TaskApprovalState.of(run: run, hold: nil, timeline: timeline(run, [approvalStep(.succeeded, outcome: StepOutcome.approved)]), stepId: 30) == .approved(merged: false, error: "Merge conflict"))
    }

    @Test func approvalStateIsMergingWhileFinishRuns() {
        let run = Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: .running, startedAt: at(0))
        let steps = [approvalStep(.succeeded, outcome: StepOutcome.approved)]
        #expect(TaskApprovalState.of(run: run, hold: nil, timeline: timeline(run, steps), stepId: 30) == .approved(merged: false, error: nil))
    }

    @Test func approvalStateIsChangesRequestedWhenSentBack() {
        let run = Run(id: 7, projectId: 1, taskId: 5, workflow: "w", status: .running, startedAt: at(0))
        let steps = [approvalStep(.succeeded, outcome: StepOutcome.changesRequested)]
        #expect(TaskApprovalState.of(run: run, hold: nil, timeline: timeline(run, steps), stepId: 30) == .changesRequested)
    }
}
