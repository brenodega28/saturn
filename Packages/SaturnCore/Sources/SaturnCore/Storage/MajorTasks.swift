import Foundation
import GRDB

enum MajorTasks {
    static let migrationName = "v48-major-task"
    static let launchWindow: TimeInterval = 600

    static func migrate(_ db: Database) throws {
        try db.alter(table: "task") { t in
            t.add(column: "majorTaskId", .integer).references("task", onDelete: .setNull)
            t.add(column: "isMajorTask", .boolean).notNull().defaults(to: false)
        }
        try db.create(index: "task_on_majorTaskId", on: "task", columns: ["majorTaskId"])
        try backfill(db)
    }

    static func backfill(_ db: Database) throws {
        let drafts = try Row.fetchAll(db, sql: """
            SELECT id, taskId, title, text, createdAt FROM chatMessage
            WHERE kind = ? AND status = ? AND json_extract(text, '$.majorTaskId') IS NULL
              AND json_array_length(json_extract(text, '$.tasks')) > 0
            ORDER BY createdAt, id
            """, arguments: [ChatMessageKind.specDraft.rawValue, ProposalStatus.started.rawValue])
        for draft in drafts { try link(draft, db) }
    }

    private static func link(_ draft: Row, _ db: Database) throws {
        let text: String = draft["text"]
        guard var info = try? JSONDecoder().decode(SpecDraftInfo.self, from: Data(text.utf8)), var tasks = info.tasks else { return }
        let commanderId: Int64 = draft["taskId"]
        let postedAt: Date = draft["createdAt"]
        let matches = try tasks.map { entry in
            try Row.fetchOne(db, sql: """
                SELECT id, createdAt FROM task
                WHERE parentChatId = ? AND title = ? AND kind = ? AND majorTaskId IS NULL AND isMajorTask = 0 AND createdAt >= ?
                ORDER BY createdAt, id LIMIT 1
                """, arguments: [commanderId, entry.title, RequestKind.task.rawValue, postedAt])
                .map { (id: $0["id"] as Int64, createdAt: $0["createdAt"] as Date) }
        }
        guard let first = matches.compactMap(\.self).map(\.createdAt).min() else { return }
        let linked = matches.map { task in task.flatMap { $0.createdAt.timeIntervalSince(first) <= launchWindow ? $0.id : nil } }
        guard let anchorId = linked.compactMap(\.self).first else { return }
        try db.execute(sql: """
            INSERT INTO task (projectId, title, body, source, status, chatModel, chatEffort, kind, parentChatId, isMajorTask, createdAt, updatedAt)
            SELECT projectId, ?, ?, source, ?, chatModel, chatEffort, kind, parentChatId, 1, ?, ? FROM task WHERE id = ?
            """, arguments: [(draft["title"] as String?) ?? "Roadmap", info.brief ?? "", ChatStatus.incoming.rawValue, first, first, anchorId])
        let majorId = db.lastInsertedRowID
        for (index, taskId) in linked.enumerated() {
            guard let taskId else { continue }
            try db.execute(sql: "UPDATE task SET majorTaskId = ? WHERE id = ?", arguments: [majorId, taskId])
            tasks[index].taskId = taskId
        }
        try db.execute(sql: """
            UPDATE task SET finishedAt = (SELECT max(run.mergedAt) FROM run JOIN task AS member ON member.id = run.taskId WHERE member.majorTaskId = task.id)
            WHERE id = ? AND NOT EXISTS (
                SELECT 1 FROM task AS member WHERE member.majorTaskId = ?
                  AND NOT EXISTS (SELECT 1 FROM run WHERE run.taskId = member.id AND run.mergedAt IS NOT NULL)
            )
            """, arguments: [majorId, majorId])
        info.majorTaskId = majorId
        info.tasks = tasks
        let messageId: Int64 = draft["id"]
        try db.execute(sql: "UPDATE chatMessage SET text = ? WHERE id = ?", arguments: [info.json, messageId])
    }
}

extension AppDatabase {
    public func tasks(majorTaskId: Int64) throws -> [Chat] {
        try writer.read { db in
            try Chat.filter(Chat.Columns.majorTaskId == majorTaskId).order(Column("id")).fetchAll(db)
        }
    }

    public func openMajorTasks() throws -> [Chat] {
        try writer.read { db in
            try Chat.filter(Chat.Columns.isMajorTask == true && Chat.Columns.closedAt == nil && Column("finishedAt") == nil).order(Column("id")).fetchAll(db)
        }
    }

    public func linkMajorTask(_ majorTaskId: Int64, to taskIds: [Int64]) throws {
        try writer.write { db in
            for taskId in taskIds {
                try db.execute(sql: "UPDATE task SET majorTaskId = ? WHERE id = ?", arguments: [majorTaskId, taskId])
            }
        }
    }

    public func linkSpecDraft(chatId: Int64, draftId: String?, majorTaskId: Int64, tasks: [Chat]) throws {
        try writer.write { db in
            guard let message = try ChatMessage.fetchOne(db, sql: """
                SELECT * FROM chatMessage WHERE taskId = ? AND kind = ? AND status = ? AND ifnull(json_extract(text, '$.draftId'), '') = ?
                ORDER BY createdAt DESC, id DESC LIMIT 1
                """, arguments: [chatId, ChatMessageKind.specDraft.rawValue, ProposalStatus.started.rawValue, draftId ?? ""]),
                  var info = message.specDraft else { return }
            info.majorTaskId = majorTaskId
            info.tasks = info.tasks.map { entries in
                entries.enumerated().map { index, entry in
                    var entry = entry
                    let task = entries.count == tasks.count ? tasks[index] : tasks.first { $0.title == entry.title }
                    entry.taskId = task?.id
                    return entry
                }
            }
            try db.execute(sql: "UPDATE chatMessage SET text = ? WHERE id = ?", arguments: [info.json, message.id])
        }
    }

    public func majorTaskSpecDrafts() throws -> [ChatMessage] {
        try writer.read { db in
            try ChatMessage.fetchAll(db, sql: """
                SELECT * FROM chatMessage WHERE kind = ? AND json_extract(text, '$.majorTaskId') IS NOT NULL ORDER BY id
                """, arguments: [ChatMessageKind.specDraft.rawValue])
        }
    }

    public func updateSpecDraftText(messageId: Int64, info: SpecDraftInfo) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE chatMessage SET text = ? WHERE id = ?", arguments: [info.json, messageId])
        }
    }
}
