import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import Testing
@testable import Saturn

@MainActor
struct TaskCardRowTests {
    let task = Chat(id: 5, projectId: 1, title: "Tidy the footer links", body: "", source: .chat, status: .running, kind: .task, parentChatId: 1, createdAt: .now, updatedAt: .now)

    @Test func mirroredCardIdsNameTheTask() {
        let question = ChatRequest(id: 40, projectId: 1, taskId: 5, kind: .question, title: "Q", createdAt: .now)
        #expect(RequestThread.Item.taskCard(task: task, item: .openQuestion(question)).id == "task-5-question-40")
    }

    @Test func ownPendingPermissionsStayAboveMirroredCards() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let question = ChatRequest(id: 40, projectId: 1, taskId: 5, kind: .question, title: "Q", createdAt: start)
        let reply = ChatMessage(id: 1, projectId: 1, taskId: 1, kind: .agent, text: "On it", createdAt: start)
        let permission = ChatMessage(id: 2, projectId: 1, taskId: 1, kind: .permission, text: "make", createdAt: start.addingTimeInterval(60))
        let items = DaemonWorkspace.placingPermissions(
            [permission], in: [.message(reply), .taskCard(task: task, item: .openQuestion(question))]
        )
        #expect(items.map(\.id) == ["message-1", "message-2", "task-5-question-40"])
    }

    @Test func rendersTheHeaderAndCardInLightAndDark() throws {
        for scheme in [ColorScheme.light, .dark] {
            let view = TaskCardRow(task: task, openTask: {}) {
                DecisionCard(title: "Gate findings need your decision", detail: "New dependency: stripe@14.2.0") { EmptyView() }
            }
            .frame(width: 640)
            let renderer = ImageRenderer(content: view.padding(20).background(Tokens.window).environment(\.colorScheme, scheme))
            renderer.scale = 2
            var image: CGImage?
            NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.cgImage }
            #expect(try #require(image).height > 80)
        }
    }
}
