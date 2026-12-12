import Foundation
import GRDB
@testable import SaturnCore

extension AppDatabase {
    func openSpecDraft(taskId: Int64) throws -> ChatMessage? {
        try writer.read { db in
            try ChatMessage
                .filter(ChatMessage.Columns.taskId == taskId && Column("kind") == ChatMessageKind.specDraft.rawValue && Column("status") == ProposalStatus.open.rawValue)
                .order(Column("id").desc)
                .fetchOne(db)
        }
    }

    func requestQuestions(taskId: Int64) throws -> [ChatRequest] {
        try writer.read { db in
            try ChatRequest
                .filter(ChatRequest.Columns.taskId == taskId)
                .filter(Column("kind") == ChatRequestKind.question.rawValue)
                .order(ChatRequest.Columns.createdAt, Column("id"))
                .fetchAll(db)
        }
    }
}

extension ChatMessage {
    var chatAttachments: [ChatAttachment] { storedAttachments.attachments }
}

extension StoredChatAttachment {
    var imageURL: URL? {
        if case .image(_, _, _, let path) = self { return URL(fileURLWithPath: path) }
        return nil
    }
}

extension Transcript {
    var activeTool: ToolActivity? {
        for entry in entries.reversed() {
            if case .tool(let tool) = entry.content, !tool.isFinished { return tool }
            if case .turnFinished = entry.content { return nil }
        }
        return nil
    }
}

extension ChatDraftStore {
    func newDraftURL(id: UUID) -> URL { directory.appending(path: "new/\(id.uuidString.lowercased()).json") }

    func chatDraftURL(chatID: Int64) -> URL { directory.appending(path: "chats/\(chatID).json") }
}

@MainActor
extension AgentRunDriver {
    var questionWindow: Duration {
        get { questionRelay.window }
        set { questionRelay.window = newValue }
    }

    func backgroundWork(runId: Int64) async {
        await memoryUpdates[runId]?.value
    }
}
