import Foundation
import GRDB

public struct ProjectMachineLink: Codable, Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "projectMachine"

    public var id: Int64?
    public var projectId: Int64
    public var daemonId: String
    public var memberProjectId: Int64
    public var path: String
    public var name: String
    public var addedAt: Date
    public var removedAt: Date?

    public init(
        id: Int64? = nil, projectId: Int64, daemonId: String, memberProjectId: Int64, path: String, name: String, addedAt: Date = .now,
        removedAt: Date? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.daemonId = daemonId.lowercased()
        self.memberProjectId = memberProjectId
        self.path = path
        self.name = name
        self.addedAt = addedAt
        self.removedAt = removedAt
    }

    public var daemon: DaemonID? { DaemonID(uuidString: daemonId) }
    public var isActive: Bool { removedAt == nil }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public struct ProjectHomeLink: Codable, Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "projectHome"

    public var id: Int64?
    public var projectId: Int64
    public var homeDaemonId: String
    public var homeProjectId: Int64
    public var linkedAt: Date
    public var unlinkedAt: Date?

    public init(id: Int64? = nil, projectId: Int64, homeDaemonId: String, homeProjectId: Int64, linkedAt: Date = .now, unlinkedAt: Date? = nil) {
        self.id = id
        self.projectId = projectId
        self.homeDaemonId = homeDaemonId.lowercased()
        self.homeProjectId = homeProjectId
        self.linkedAt = linkedAt
        self.unlinkedAt = unlinkedAt
    }

    public var homeDaemon: DaemonID? { DaemonID(uuidString: homeDaemonId) }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension AppDatabase {
    static func createProjectMachineTable(_ db: Database) throws {
        try db.alter(table: "project") { t in t.add(column: "rootCommit", .text) }
        try db.create(table: ProjectMachineLink.databaseTableName) { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("projectId", .integer).notNull().indexed().references("project", onDelete: .cascade)
            t.column("daemonId", .text).notNull()
            t.column("memberProjectId", .integer).notNull()
            t.column("path", .text).notNull()
            t.column("name", .text).notNull()
            t.column("addedAt", .datetime).notNull()
            t.column("removedAt", .datetime)
        }
    }

    static func createProjectHomeTable(_ db: Database) throws {
        try db.create(table: ProjectHomeLink.databaseTableName) { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("projectId", .integer).notNull().indexed().references("project", onDelete: .cascade)
            t.column("homeDaemonId", .text).notNull()
            t.column("homeProjectId", .integer).notNull()
            t.column("linkedAt", .datetime).notNull()
            t.column("unlinkedAt", .datetime)
        }
    }

    static func addChatMachine(_ db: Database) throws {
        try db.alter(table: "task") { t in t.add(column: "machineDaemonId", .text) }
    }

    public func machineLinks(projectId: Int64) throws -> [ProjectMachineLink] {
        try writer.read { db in
            try ProjectMachineLink.filter(Column("projectId") == projectId).order(Column("addedAt"), Column("id")).fetchAll(db)
        }
    }

    public func activeMachineLinks(projectId: Int64) throws -> [ProjectMachineLink] {
        try machineLinks(projectId: projectId).filter(\.isActive)
    }

    public func activeMachineLink(projectId: Int64, daemon: DaemonID) throws -> ProjectMachineLink? {
        try activeMachineLinks(projectId: projectId).first { $0.daemon == daemon }
    }

    @discardableResult
    public func insert(_ link: ProjectMachineLink) throws -> ProjectMachineLink {
        try writer.write { db in
            var link = link
            try link.insert(db)
            return link
        }
    }

    public func removeMachineLink(id: Int64, at date: Date = .now) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE projectMachine SET removedAt = ? WHERE id = ? AND removedAt IS NULL", arguments: [date, id])
        }
    }

    public func activeHomeLink(projectId: Int64) throws -> ProjectHomeLink? {
        try writer.read { db in
            try ProjectHomeLink.filter(Column("projectId") == projectId && Column("unlinkedAt") == nil).order(Column("id").desc).fetchOne(db)
        }
    }

    public func activeHomeLinks() throws -> [ProjectHomeLink] {
        try writer.read { db in try ProjectHomeLink.filter(Column("unlinkedAt") == nil).order(Column("id")).fetchAll(db) }
    }

    @discardableResult
    public func insert(_ link: ProjectHomeLink) throws -> ProjectHomeLink {
        try writer.write { db in
            var link = link
            try link.insert(db)
            return link
        }
    }

    public func unlinkHome(projectId: Int64, at date: Date = .now) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE projectHome SET unlinkedAt = ? WHERE projectId = ? AND unlinkedAt IS NULL", arguments: [date, projectId])
        }
    }

    public func localProject(path: String) throws -> Project? {
        try writer.read { db in try Project.filter(Project.Columns.path == path && Project.Columns.host == nil).fetchOne(db) }
    }

    public func setRootCommit(_ sha: String?, projectId: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE project SET rootCommit = ? WHERE id = ?", arguments: [sha, projectId])
        }
    }

    public func chatMachine(chatId: Int64) throws -> String? {
        try writer.read { db in
            try String.fetchOne(db, sql: "SELECT machineDaemonId FROM task WHERE id = ?", arguments: [chatId])
        }
    }

    public func setChatMachine(chatId: Int64, daemonId: String?) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE task SET machineDaemonId = ? WHERE id = ?", arguments: [daemonId?.lowercased(), chatId])
        }
    }

    public func chatIDs(projectId: Int64, onMachine daemonId: String) throws -> [Int64] {
        try writer.read { db in
            try Int64.fetchAll(
                db, sql: "SELECT id FROM task WHERE projectId = ? AND lower(machineDaemonId) = ? ORDER BY id", arguments: [projectId, daemonId.lowercased()]
            )
        }
    }

    public func moveChatsHome(projectId: Int64, from daemonId: String) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE task SET machineDaemonId = NULL WHERE projectId = ? AND lower(machineDaemonId) = ?",
                arguments: [projectId, daemonId.lowercased()]
            )
        }
    }
}
