import Foundation
import GRDB

extension AppDatabase {
    @discardableResult
    public func createChatRequest(_ item: ChatRequest) throws -> ChatRequest {
        try writer.write { db in try ChatRequest.insertAttached(item, db) }
    }

    @discardableResult
    public func raiseOrUpdateFailure(_ item: ChatRequest, now: Date = .now) throws -> ChatRequest {
        try writer.write { db in
            guard item.kind == .failure, var existing = try ChatRequest.latestFailure(matching: item, db) else {
                return try ChatRequest.insertAttached(item, db)
            }
            let count = FailureRepeat.count(in: existing.body) + 1
            existing.body = FailureRepeat.body(item.body, count: count)
            existing.createdAt = item.createdAt
            if existing.status != .open {
                existing.status = .open
                existing.resolvedAt = nil
                existing.response = nil
            }
            try existing.update(db)
            return existing
        }
    }

    public func chatRequests(taskId: Int64) throws -> [ChatRequest] {
        try writer.read { db in
            try ChatRequest
                .filter(ChatRequest.Columns.taskId == taskId)
                .order(ChatRequest.Columns.createdAt, Column("id"))
                .fetchAll(db)
        }
    }

    public func chatRequest(id: Int64) throws -> ChatRequest? {
        try writer.read { db in try ChatRequest.fetchOne(db, id: id) }
    }

    @discardableResult
    public func resolveChatRequest(id: Int64, response: String? = nil, status: ChatRequestState = .answered, now: Date = .now) throws -> ChatRequest? {
        try writer.write { db in
            guard var item = try ChatRequest.fetchOne(db, id: id) else { return nil }
            item.status = status
            item.response = response
            item.resolvedAt = now
            try item.update(db)
            return item
        }
    }

    public func openChatRequests(projectId: Int64) throws -> [ChatRequest] {
        try writer.read { db in
            try ChatRequest
                .filter(ChatRequest.Columns.projectId == projectId)
                .filter(ChatRequest.Columns.status == ChatRequestState.open.rawValue)
                .order(ChatRequest.Columns.createdAt, Column("id"))
                .fetchAll(db)
        }
    }

    public func chatRequests(runId: Int64) throws -> [ChatRequest] {
        try writer.read { db in
            try ChatRequest
                .filter(ChatRequest.Columns.runId == runId)
                .order(ChatRequest.Columns.createdAt, Column("id"))
                .fetchAll(db)
        }
    }
}

enum FailureRepeat {
    static let migrationName = "v50-coalesce-failure-cards"
    private static let prefix = " · Happened "
    private static let suffix = " times"

    static func body(_ body: String, count: Int) -> String {
        count > 1 ? body + prefix + String(count) + suffix : body
    }

    static func count(in body: String) -> Int {
        guard body.hasSuffix(suffix), let start = body.range(of: prefix, options: .backwards) else { return 1 }
        let digits = body[start.upperBound..<body.index(body.endIndex, offsetBy: -suffix.count)]
        return Int(digits).map { max($0, 1) } ?? 1
    }

    static func dismissDuplicates(_ db: Database, now: Date = .now) throws {
        try db.execute(sql: """
            UPDATE chatRequest SET status = ?, resolvedAt = ?
            WHERE kind = ? AND status = ? AND EXISTS (
                SELECT 1 FROM chatRequest AS newer
                WHERE newer.kind = chatRequest.kind AND newer.status = chatRequest.status
                  AND newer.runId IS chatRequest.runId AND newer.agentId IS chatRequest.agentId AND newer.title = chatRequest.title
                  AND (newer.createdAt > chatRequest.createdAt OR (newer.createdAt = chatRequest.createdAt AND newer.id > chatRequest.id))
            )
            """, arguments: [ChatRequestState.dismissed.rawValue, now, ChatRequestKind.failure.rawValue, ChatRequestState.open.rawValue])
    }
}

extension ChatRequest {
    static func latestFailure(matching item: ChatRequest, _ db: Database) throws -> ChatRequest? {
        try ChatRequest.fetchOne(db, sql: """
            SELECT * FROM chatRequest
            WHERE kind = ? AND runId IS ? AND agentId IS ? AND title = ?
            ORDER BY createdAt DESC, id DESC LIMIT 1
            """, arguments: [ChatRequestKind.failure.rawValue, item.runId, item.agentId, item.title])
    }

    static func insertAttached(_ request: ChatRequest, _ db: Database) throws -> ChatRequest {
        var request = request
        request.taskId = try chatID(for: request, db)
        try request.insert(db)
        return request
    }

    static func chatID(for request: ChatRequest, _ db: Database) throws -> Int64 {
        if let taskId = request.taskId { return taskId }
        if let runId = request.runId, let taskId = try Int64.fetchOne(db, sql: "SELECT taskId FROM run WHERE id = ?", arguments: [runId]) {
            return taskId
        }
        if let agentId = request.agentId, let taskId = try Int64.fetchOne(db, sql: "SELECT taskId FROM agent WHERE id = ?", arguments: [agentId]) {
            return taskId
        }
        if let taskId = try latestOpenChatID(projectId: request.projectId, db) {
            return taskId
        }
        var chat = Chat(
            projectId: request.projectId, title: request.title, body: request.body, source: .chat,
            status: request.status == .open ? .waitingOnYou : .done, createdAt: request.createdAt, updatedAt: request.createdAt
        )
        try chat.insert(db)
        guard let id = chat.id else { throw DatabaseError(message: "The new chat for “\(request.title)” has no id.") }
        return id
    }

    static func latestOpenChatID(projectId: Int64, _ db: Database) throws -> Int64? {
        try Int64.fetchOne(db, sql: """
            SELECT id FROM task WHERE projectId = ? AND closedAt IS NULL
            ORDER BY updatedAt DESC, id DESC LIMIT 1
            """, arguments: [projectId])
    }
}
