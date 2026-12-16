import Foundation
import GRDB

public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    public let isReplica: Bool

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        self.isReplica = false
        try Self.migrator.migrate(writer)
    }

    init(replicaWriter writer: any DatabaseWriter) {
        self.writer = writer
        self.isReplica = true
    }

    public static var latestMigration: String {
        migrator.migrations.last ?? ""
    }

    public static func isOlderThanApp(schema: String?) -> Bool {
        guard let schema, let index = migrator.migrations.firstIndex(of: schema) else { return false }
        return index < migrator.migrations.count - 1
    }

    public static func open(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        return try AppDatabase(DatabasePool(path: url.path, configuration: configuration))
    }

    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }
}

extension AppDatabase {
    public static let globalProjectName = "All projects"

    @discardableResult
    public func globalProject(home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), now: Date = .now) throws -> Project {
        try writer.write { db in
            if let global = try Self.globalProject(db: db) {
                try Self.clearOnboarding(of: global, db: db)
                return global
            }
            var path = home.standardizedFileURL.path
            if try Project.filter(Project.Columns.path == path && Project.Columns.host == nil).fetchCount(db) > 0 {
                path = Self.globalPath(home: path)
            }
            var project = Project(name: Self.globalProjectName, path: path, isOpen: true, createdAt: now, lastOpenedAt: now, kind: .global)
            try project.insert(db)
            return project
        }
    }

    static func clearOnboarding(of global: Project, db: Database) throws {
        guard let id = global.id else { return }
        try db.execute(sql: "UPDATE task SET isOnboarding = 0 WHERE projectId = ? AND isOnboarding = 1", arguments: [id])
        try db.execute(
            sql: "UPDATE task SET title = ? WHERE projectId = ? AND kind = 'chat' AND title = ?",
            arguments: [AgentKind.general.name, id, "Set up \(global.name)"]
        )
    }

    static func globalPath(home: String) -> String {
        home.hasSuffix("/") ? home : home + "/"
    }

    public func liveProjects() throws -> [Project] {
        let global = try existingGlobalProject().map { [$0] } ?? []
        return try openProjects() + global
    }

    public func existingGlobalProject() throws -> Project? {
        try writer.read { db in try Self.globalProject(db: db) }
    }

    static func globalProject(db: Database) throws -> Project? {
        try Project.filter(Project.Columns.kind == ProjectKind.global.rawValue).order(Column("id")).fetchOne(db)
    }

    @discardableResult
    public func generalChat() throws -> Chat {
        try ensureMainChat(projectId: try globalProject().id ?? -1)
    }

    public func specDraftTarget(chatId: Int64, draftId: String?) throws -> Int64? {
        try writer.read { db in
            try Int64.fetchOne(db, sql: """
                SELECT json_extract(text, '$.projectId') FROM chatMessage
                WHERE taskId = ? AND kind = ? AND ifnull(json_extract(text, '$.draftId'), '') = ?
                ORDER BY id DESC LIMIT 1
                """, arguments: [chatId, ChatMessageKind.specDraft.rawValue, draftId ?? ""])
        }
    }

    public func mainChat(projectId: Int64) throws -> Chat? {
        try writer.read { db in try Self.mainChat(projectId: projectId, db: db) }
    }

    static func mainChat(projectId: Int64, db: Database) throws -> Chat? {
        try Chat
            .filter(Chat.Columns.projectId == projectId && Chat.Columns.kind == RequestKind.chat.rawValue && Chat.Columns.closedAt == nil)
            .order(Column("id").desc)
            .fetchOne(db)
    }

    public func tasks(parentChatId: Int64) throws -> [Chat] {
        try writer.read { db in
            try Chat.filter(Chat.Columns.parentChatId == parentChatId && Chat.Columns.kind == RequestKind.task.rawValue).order(Column("id")).fetchAll(db)
        }
    }

    public func tasks(projectId: Int64) throws -> [Chat] {
        try writer.read { db in
            try Chat.filter(Chat.Columns.projectId == projectId && Chat.Columns.kind == RequestKind.task.rawValue).order(Column("id")).fetchAll(db)
        }
    }

    public func childTasks() throws -> [Chat] {
        try writer.read { db in
            try Chat.filter(Chat.Columns.kind == RequestKind.task.rawValue && Chat.Columns.parentChatId != nil).order(Column("id")).fetchAll(db)
        }
    }

    public func archivedChats(projectId: Int64) throws -> [Chat] {
        try writer.read { db in
            let main = try Self.mainChat(projectId: projectId, db: db)?.id ?? -1
            return try Chat.fetchAll(db, sql: """
                SELECT task.* FROM task
                WHERE task.projectId = ? AND task.kind = 'chat' AND task.id <> ?
                  AND (EXISTS (SELECT 1 FROM chatMessage WHERE chatMessage.taskId = task.id)
                       OR EXISTS (SELECT 1 FROM task AS child WHERE child.parentChatId = task.id))
                ORDER BY task.updatedAt DESC, task.id DESC
                """, arguments: [projectId, main])
        }
    }

    static func isEmpty(chatId: Int64, db: Database) throws -> Bool {
        try !Bool.fetchOne(db, sql: """
            SELECT EXISTS (SELECT 1 FROM chatMessage WHERE taskId = ?)
                OR EXISTS (SELECT 1 FROM task WHERE parentChatId = ?)
                OR EXISTS (SELECT 1 FROM agent WHERE taskId = ?)
                OR EXISTS (SELECT 1 FROM run WHERE taskId = ?)
            """, arguments: [chatId, chatId, chatId, chatId])!
    }

    static func mainChatTitle(projectId: Int64, db: Database) throws -> String {
        let kind = try String.fetchOne(db, sql: "SELECT kind FROM project WHERE id = ?", arguments: [projectId])
        return kind == ProjectKind.global.rawValue ? AgentKind.general.name : AgentKind.commander.name
    }

    @discardableResult
    public func ensureMainChat(projectId: Int64, now: Date = .now) throws -> Chat {
        try writer.write { db in
            if let main = try Self.mainChat(projectId: projectId, db: db) { return main }
            let previous = try Self.latestMainChat(projectId: projectId, db: db)
            var chat = Chat(
                projectId: projectId, title: try Self.mainChatTitle(projectId: projectId, db: db), body: "", source: .chat, status: .incoming,
                planMode: Self.inheritedPlanMode(from: previous), grillLevel: previous?.grillLevel, createdAt: now, updatedAt: now
            )
            try chat.insert(db)
            return chat
        }
    }

    @discardableResult
    public func startNewMainChat(projectId: Int64, title: String, body: String, now: Date = .now) throws -> Chat {
        var chat = try startNewMainChat(projectId: projectId, reusingEmpty: true, now: now)
        chat.title = title
        chat.body = body
        chat.createdAt = now
        chat.updatedAt = now
        try writer.write { db in try chat.update(db) }
        return chat
    }

    @discardableResult
    public func startNewMainChat(projectId: Int64, reusingEmpty: Bool = false, now: Date = .now) throws -> Chat {
        try writer.write { db in
            if reusingEmpty, let main = try Self.mainChat(projectId: projectId, db: db), let id = main.id, try Self.isEmpty(chatId: id, db: db) {
                return main
            }
            let previous = try Self.latestMainChat(projectId: projectId, db: db)
            try db.execute(sql: """
                UPDATE task SET closedAt = ?, closeReason = ?, finishedAt = NULL, updatedAt = ?
                WHERE projectId = ? AND kind = 'chat' AND closedAt IS NULL
                """, arguments: [now, RequestCloseReason.archived.rawValue, now, projectId])
            var chat = Chat(
                projectId: projectId, title: try Self.mainChatTitle(projectId: projectId, db: db), body: "", source: .chat, status: .incoming,
                planMode: Self.inheritedPlanMode(from: previous), grillLevel: previous?.grillLevel, createdAt: now, updatedAt: now
            )
            try chat.insert(db)
            return chat
        }
    }

    static func latestMainChat(projectId: Int64, db: Database) throws -> Chat? {
        try Chat.filter(Column("projectId") == projectId && Column("kind") == RequestKind.chat.rawValue).order(Column("id").desc).fetchOne(db)
    }

    static func inheritedPlanMode(from previous: Chat?) -> PlanMode? {
        previous == nil ? .auto : previous?.planMode
    }
}
