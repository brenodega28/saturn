import Foundation
import GRDB

public struct ClearedSection: Codable, Sendable, Hashable, Identifiable {
    public var clearedAt: Date
    public var messages: [ChatMessage]

    public var id: Date { clearedAt }

    public init(clearedAt: Date, messages: [ChatMessage]) {
        self.clearedAt = clearedAt
        self.messages = messages
    }
}

public struct ClearedHistory: Codable, Sendable, Hashable {
    public var sections: [ClearedSection]

    public init(sections: [ClearedSection]) { self.sections = sections }

    public init(messages: [ChatMessage]) {
        let grouped = Dictionary(grouping: messages.filter { $0.clearedAt != nil }) { $0.clearedAt! }
        sections = grouped.keys.sorted(by: >).map { ClearedSection(clearedAt: $0, messages: grouped[$0] ?? []) }
    }
}

extension AppDatabase {
    @discardableResult
    public func clearChatMessages(chatId: Int64, note: String, at date: Date) throws -> Chat? {
        try writer.write { db in
            guard var chat = try Chat.fetchOne(db, id: chatId) else { return nil }
            try Self.denyOpenSpecDrafts(chatId: chatId, db: db)
            try db.execute(
                sql: """
                    UPDATE chatMessage SET clearedAt = ?
                    WHERE taskId = ? AND clearedAt IS NULL
                      AND NOT (kind IN (?, ?) AND status IN (?, ?))
                      AND NOT (kind = ? AND ifnull(permissionStatus, '') = ?)
                    """,
                arguments: [
                    date, chatId,
                    ChatMessageKind.proposal.rawValue, ChatMessageKind.setupProposal.rawValue,
                    ProposalStatus.open.rawValue, ProposalStatus.starting.rawValue,
                    ChatMessageKind.permission.rawValue, PermissionCardStatus.pending.rawValue,
                ]
            )
            var message = ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: note, createdAt: date)
            try message.insert(db)
            try db.execute(sql: "UPDATE task SET lastClearedAt = ?, updatedAt = ? WHERE id = ?", arguments: [date, date, chatId])
            chat.lastClearedAt = date
            chat.updatedAt = date
            return chat
        }
    }

    public func clearedHistory(chatId: Int64) throws -> ClearedHistory {
        ClearedHistory(messages: try allChatMessages(taskId: chatId))
    }
}

extension ChatSession {
    public nonisolated static let clearedNote = "Chat cleared"

    public func checkCanClear(_ chat: Chat) throws {
        guard chat.id != nil else { throw ChatActionError.notFound }
        guard chat.isMainChat else { throw ChatSessionError.clearOnlyMainChats }
        guard !chat.isArchived else { throw ChatSessionError.archivedChat }
    }

    @discardableResult
    public func clear(chat: Chat, now: Date = .now) async throws -> Chat {
        guard let chatId = chat.id, let current = try database.task(id: chatId) else { throw ChatActionError.notFound }
        try checkCanClear(current)
        let session = ownerSession(for: current)
        if let session { await stopTurn(of: session) }
        let openSpecs = try database.openSpecDrafts(chatId: chatId)
        guard let cleared = try database.clearChatMessages(chatId: chatId, note: Self.clearedNote, at: now) else { throw ChatActionError.notFound }
        for spec in openSpecs { await closeDraft(of: spec) }
        session?.clearSession()
        return cleared
    }

    private func stopTurn(of session: AgentSession) async {
        guard session.isRunning || session.isQueued else { return }
        session.stop()
        let deadline = ContinuousClock.now + runtime.stopGracePeriod + .seconds(5)
        while session.isRunning, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        if session.isRunning { session.terminateForDeletion() }
    }
}
