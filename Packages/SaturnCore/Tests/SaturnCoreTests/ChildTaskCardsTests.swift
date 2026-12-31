import Foundation
import Testing
@testable import SaturnCore

@Suite struct ChildTaskCardsTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    var owner: Chat {
        Chat(id: 1, projectId: 1, title: "Commander", body: "", source: .chat, status: .running, createdAt: at(0), updatedAt: at(0))
    }

    func child(_ id: Int64, parent: Int64 = 1, closed: Bool = false) -> Chat {
        Chat(
            id: id, projectId: 1, title: "Task \(id)", body: "", source: .chat, status: .running, closedAt: closed ? at(50) : nil,
            kind: .task, parentChatId: parent, createdAt: at(0), updatedAt: at(0)
        )
    }

    func question(_ id: Int64, task: Int64, _ minutes: Double, status: ChatRequestState = .open) -> ChatRequest {
        ChatRequest(id: id, projectId: 1, taskId: task, kind: .question, title: "Q\(id)", status: status, createdAt: at(minutes))
    }

    func permission(_ id: Int64, task: Int64, _ minutes: Double, status: PermissionCardStatus? = nil) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: task, kind: .permission, text: "make", createdAt: at(minutes), permissionStatus: status)
    }

    func cards(
        _ task: Chat, messages: [ChatMessage] = [], runs: [Run] = [], timelines: [Int64: RunTimeline] = [:],
        requests: [ChatRequest] = [], held: Set<Int64> = []
    ) -> ChildTaskCards? {
        ChildTaskCards.of(task, ownerChatId: 1, messages: messages, runs: runs, timelines: timelines, requests: requests, heldRunIDs: held)
    }

    func heldRun(_ id: Int64, task: Int64, reason: HoldReason, _ minutes: Double) -> (Run, RunTimeline) {
        let run = Run(id: id, projectId: 1, taskId: task, workflow: "w", status: .waitingOnYou, startedAt: at(minutes))
        let request = ChatRequest(id: 900 + id, projectId: 1, taskId: task, runId: id, kind: .approval, title: "Decide", createdAt: at(minutes + 1))
        let timeline = RunTimeline(
            run: run, pipeline: DeliveryPipeline(), steps: [],
            hold: RunHold(reason: reason, stepId: "s", requestId: request.id, message: "Decide"), inbox: [request]
        )
        return (run, timeline)
    }

    @Test func mirrorsEveryLiveItemKind() throws {
        let (run, timeline) = heldRun(7, task: 2, reason: .gates, 1)
        let notice = ChatRequest(id: 41, projectId: 1, taskId: 2, kind: .budget, title: "Budget reached", createdAt: at(3))
        let group = try #require(cards(
            child(2), messages: [permission(5, task: 2, 4)], runs: [run], timelines: [7: timeline],
            requests: [question(40, task: 2, 2), notice], held: [7]
        ))

        #expect(group.items.map(\.id) == ["message-5", "question-40", "hold-7", "notice-41"])
        #expect(group.raisedAt == at(2))
    }

    func spendNotice(_ id: Int64, task: Int64, _ minutes: Double, milestone: Double = 10) -> ChatRequest {
        ChatRequest(id: id, projectId: 1, taskId: task, kind: .notice, title: ChatSpendWarning.title(for: milestone), createdAt: at(minutes))
    }

    @Test(arguments: ChatSpendWarning.milestonesUSD) func spendNoticesAreNotMirrored(milestone: Double) {
        #expect(cards(child(2), requests: [spendNotice(60, task: 2, 1, milestone: milestone)]) == nil)
    }

    @Test func spendNoticeChangesNeitherItemsNorRaisedAt() throws {
        let group = try #require(cards(child(2), requests: [spendNotice(60, task: 2, 1), question(40, task: 2, 2)]))

        #expect(group.items.map(\.id) == ["question-40"])
        #expect(group.raisedAt == at(2))
    }

    @Test func otherNoticesAreStillMirrored() throws {
        let other = ChatRequest(id: 61, projectId: 1, taskId: 2, kind: .notice, title: "This chat has passed its review", createdAt: at(1))
        let group = try #require(cards(child(2), requests: [other]))

        #expect(group.items.map(\.id) == ["notice-61"])
    }

    @Test func spendNoticesOfOwnedMajorTaskMembersAreNotMirrored() throws {
        var member = child(2, parent: 9)
        member.majorTaskId = 100
        let group = try #require(ChildTaskCards.of(
            member, ownerChatId: 1, messages: [], runs: [], timelines: [:],
            requests: [spendNotice(60, task: 2, 1), question(40, task: 2, 2)], heldRunIDs: [], ownedMajorTaskIds: [100]
        ))

        #expect(group.items.map(\.id) == ["question-40"])
    }

    @Test func theTaskChatKeepsItsSpendNotice() {
        let thread = RequestThread(
            task: child(2), messages: [], runs: [], timelines: [:], requests: [spendNotice(60, task: 2, 1)], heldRunIDs: []
        )

        #expect(thread.items.filter(\.isLive).map(\.id) == ["notice-60"])
    }

    @Test func storedSpendNoticesAreLeftOutOfTheOwnerChat() throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/shopfront"))
        let main = try database.ensureMainChat(projectId: project.id!)
        var chat = Chat(projectId: project.id!, title: "Task", body: "", source: .chat, status: .running, kind: .task, createdAt: at(0), updatedAt: at(0))
        chat.parentChatId = main.id
        let task = try database.insert(chat)
        _ = try database.createChatRequest(ChatRequest(
            projectId: project.id!, taskId: task.id!, kind: .notice, title: ChatSpendWarning.title(for: 25), createdAt: at(1)
        ))

        #expect(database.childTaskCards(ownerChatId: main.id!).isEmpty)

        _ = try database.createChatRequest(ChatRequest(projectId: project.id!, taskId: task.id!, kind: .question, title: "Which?", createdAt: at(2)))

        let groups = database.childTaskCards(ownerChatId: main.id!)
        #expect(groups.map(\.task.id) == [task.id])
        #expect(groups.first?.items.count == 1)
        #expect(groups.first?.raisedAt == at(2))
    }

    @Test func everyHoldReasonIsMirrored() throws {
        for reason in HoldReason.allCases {
            let (run, timeline) = heldRun(7, task: 2, reason: reason, 1)
            let group = try #require(cards(child(2), runs: [run], timelines: [7: timeline], held: [7]))
            #expect(group.items.map(\.id) == ["hold-7"])
        }
    }

    @Test func resolvedItemsAreLeftOut() {
        let (run, timeline) = heldRun(7, task: 2, reason: .gates, 1)
        let dismissed = ChatRequest(id: 42, projectId: 1, taskId: 2, kind: .notice, title: "Old", status: .dismissed, createdAt: at(1))
        let group = cards(
            child(2), messages: [permission(5, task: 2, 4, status: .allowed), permission(6, task: 2, 5, status: .denied)],
            runs: [run], timelines: [7: timeline], requests: [question(40, task: 2, 2, status: .answered), dismissed], held: []
        )
        #expect(group == nil)
    }

    @Test func closedTasksAndOtherChatsAreLeftOut() {
        let open = [question(40, task: 2, 2)]
        #expect(cards(child(2, closed: true), requests: open) == nil)
        #expect(cards(child(2, parent: 9), requests: open) == nil)
        #expect(cards(owner, requests: open) == nil)
        #expect(cards(child(2), requests: open) != nil)
    }

    @Test func mirroredCardsSitAtTheBottomGroupedByTaskOldestFirst() throws {
        let newer = try #require(cards(child(3), requests: [question(50, task: 3, 1), question(51, task: 3, 9)]))
        let older = try #require(cards(child(2), messages: [permission(5, task: 2, 8)], requests: [question(40, task: 2, 0.5)]))
        let message = ChatMessage(id: 1, projectId: 1, taskId: 1, kind: .user, text: "Hi", createdAt: at(10))

        let thread = RequestThread(
            task: owner, messages: [message], runs: [], timelines: [:], requests: [], heldRunIDs: [],
            childTasks: [newer, older, ChildTaskCards(task: child(4), items: [])]
        )

        #expect(thread.items.map(\.id) == [
            "message-1", "task-2-message-5", "task-2-question-40", "task-3-question-50", "task-3-question-51",
        ])
        #expect(thread.items.dropFirst().allSatisfy { $0.isLive })
        guard case .taskCard(let task, .openQuestion(let request)) = thread.items[2] else { Issue.record("Not a task card"); return }
        #expect(task.id == 2 && request.id == 40)
    }
}
