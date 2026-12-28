import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct RoadmapDependenciesTests {
    static func chat(_ id: Int64, _ title: String, closeReason: RequestCloseReason? = nil) -> Chat {
        var chat = Chat(id: id, projectId: 1, title: title, body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)
        if let closeReason {
            chat.closedAt = .now
            chat.closeReason = closeReason
        }
        return chat
    }

    @Test func detailNamesTheFirstPendingDependencyAndCountsTheRest() {
        #expect(WaitingOn.detail([]) == nil)
        #expect(WaitingOn.detail(["A"]) == "Waiting on A")
        #expect(WaitingOn.detail(["A", "B"]) == "Waiting on A +1")
        #expect(WaitingOn.detail(["A", "B", "C"]) == "Waiting on A +2")
    }

    @Test func mergedDependenciesAreNotPending() {
        let chats: [Int64: Chat] = [1: Self.chat(1, "A"), 2: Self.chat(2, "B", closeReason: .done), 3: Self.chat(3, "C", closeReason: .dropped)]
        #expect(WaitingOn.titles(dependsOn: [1, 2, 3, 9], chats: chats) == ["A", "C"])
    }

    @Test func dependentsPromptListsEveryDependent() {
        let prompt = DependentsPrompt(
            daemon: UUID(), chat: Self.chat(1, "A"), action: .delete,
            dependents: [DependentTask(id: 2, title: "B"), DependentTask(id: 3, title: "C")]
        )
        #expect(prompt.title == "Delete “A”?")
        #expect(prompt.message.contains("• B\n• C"))
        #expect(prompt.confirmTitle == "Delete and Delete 2 Dependents")
    }

    @Test func dependentsResponseDecodes() throws {
        let json = #"{"dependents":[{"id":2,"title":"B"}]}"#
        let response = try JSONDecoder().decode(DependentsResponse.self, from: Data(json.utf8))
        #expect(response.dependents == [DependentTask(id: 2, title: "B")])
    }

    @Test func roadmapTasksDecodeFromTheSpecDraftMessage() {
        let json = #"{"version":1,"criteria":2,"tasks":[{"key":"a","title":"A","brief":"Do A","dependsOn":[],"workers":[]},{"key":"b","title":"B","brief":"Do B","dependsOn":["a"],"workers":[]}]}"#
        let message = ChatMessage(projectId: 1, taskId: 1, kind: .specDraft, text: json, createdAt: .now)
        #expect(message.roadmapTasks.map(\.key) == ["a", "b"])
        #expect(message.roadmapTasks[1].dependsOn == ["a"])
    }

    @Test func singleTaskSpecDraftHasNoRoadmapTasks() {
        let message = ChatMessage(projectId: 1, taskId: 1, kind: .specDraft, text: #"{"version":1,"criteria":2}"#, createdAt: .now)
        #expect(message.roadmapTasks.isEmpty)
    }
}
