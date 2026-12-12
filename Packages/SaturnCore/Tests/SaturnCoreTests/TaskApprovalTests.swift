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

    func note(_ id: Int64, title: String?, _ minutes: Double) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: 1, kind: .note, text: "Task “Ship” is ready to merge — saturn://chat/5", title: title, createdAt: at(minutes))
    }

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

    @Test func readyToMergeNotesStayPlainNotesInEveryChat() {
        let messages = [note(1, title: "task-report:5:ready-to-merge:7:30", 1), note(2, title: "task-report:5:ready-to-merge", 2)]
        for chat in [chat(), chat(kind: .task), chat(closeReason: .archived)] {
            let thread = RequestThread(task: chat, messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [])
            #expect(thread.items.map(\.id) == ["message-1", "message-2"])
            #expect(!thread.items.contains { $0.isLive })
        }
    }
}
