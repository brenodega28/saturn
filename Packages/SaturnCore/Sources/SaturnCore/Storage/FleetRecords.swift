import Foundation
import GRDB

public struct FleetHost: Codable, Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "fleetHost"

    public var id: Int64?
    public var destination: String
    public var daemonId: String?
    public var name: String?
    public var addedAt: Date

    public init(id: Int64? = nil, destination: String, daemonId: String? = nil, name: String? = nil, addedAt: Date = .now) {
        self.id = id
        self.destination = destination
        self.daemonId = daemonId
        self.name = name
        self.addedAt = addedAt
    }

    public var displayName: String { SSHDestination.displayName(destination) }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public struct RemoteTaskRef: Codable, Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "remoteTask"

    public var id: Int64?
    public var destination: String
    public var daemonId: String
    public var remoteTaskId: Int64
    public var remoteProjectId: Int64
    public var projectName: String
    public var title: String
    public var originChatId: Int64
    public var lastState: String?
    public var createdAt: Date

    public init(
        id: Int64? = nil, destination: String, daemonId: String, remoteTaskId: Int64, remoteProjectId: Int64, projectName: String, title: String,
        originChatId: Int64, lastState: String? = nil, createdAt: Date = .now
    ) {
        self.id = id
        self.destination = destination
        self.daemonId = daemonId.lowercased()
        self.remoteTaskId = remoteTaskId
        self.remoteProjectId = remoteProjectId
        self.projectName = projectName
        self.title = title
        self.originChatId = originChatId
        self.lastState = lastState
        self.createdAt = createdAt
    }

    public var hostName: String { SSHDestination.displayName(destination) }

    public var link: String { crossDaemonTask.link }

    var crossDaemonTask: CrossDaemonTask {
        CrossDaemonTask(
            daemon: daemonId.lowercased(), taskID: remoteTaskId, originChatID: originChatId, title: title,
            label: "in \(projectName) · SSH · \(hostName)", machine: hostName, runsOn: "\(hostName)’s daemon", lastState: lastState
        )
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public struct TaskOrigin: Codable, Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "taskOrigin"

    public var id: Int64?
    public var taskId: Int64
    public var daemonId: String
    public var daemonName: String?
    public var chatId: Int64

    public init(id: Int64? = nil, taskId: Int64, daemonId: String, daemonName: String? = nil, chatId: Int64) {
        self.id = id
        self.taskId = taskId
        self.daemonId = daemonId.lowercased()
        self.daemonName = daemonName
        self.chatId = chatId
    }

    public var daemon: DaemonID? { DaemonID(uuidString: daemonId) }

    public var link: String {
        ChatLink(requestID: chatId, daemon: daemon).url.absoluteString
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension AppDatabase {
    static func createFleetTables(_ db: Database) throws {
        try db.create(table: FleetHost.databaseTableName) { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("destination", .text).notNull().unique()
            t.column("daemonId", .text)
            t.column("name", .text)
            t.column("addedAt", .datetime).notNull()
        }
        try db.create(table: RemoteTaskRef.databaseTableName) { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("destination", .text).notNull()
            t.column("daemonId", .text).notNull()
            t.column("remoteTaskId", .integer).notNull()
            t.column("remoteProjectId", .integer).notNull()
            t.column("projectName", .text).notNull()
            t.column("title", .text).notNull()
            t.column("originChatId", .integer).notNull().indexed().references("task", onDelete: .cascade)
            t.column("lastState", .text)
            t.column("createdAt", .datetime).notNull()
            t.uniqueKey(["daemonId", "remoteTaskId"])
        }
        try db.create(table: TaskOrigin.databaseTableName) { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("taskId", .integer).notNull().unique().references("task", onDelete: .cascade)
            t.column("daemonId", .text).notNull()
            t.column("daemonName", .text)
            t.column("chatId", .integer).notNull()
        }
    }

    public func fleetHosts() throws -> [FleetHost] {
        try writer.read { db in try FleetHost.order(Column("addedAt"), Column("id")).fetchAll(db) }
    }

    @discardableResult
    public func registerFleetHost(_ destination: String) throws -> FleetHost {
        try writer.write { db in
            if let existing = try FleetHost.filter(Column("destination") == destination).fetchOne(db) { return existing }
            var host = FleetHost(destination: destination)
            try host.insert(db)
            return host
        }
    }

    public func unregisterFleetHost(_ destination: String) throws {
        _ = try writer.write { db in try FleetHost.filter(Column("destination") == destination).deleteAll(db) }
    }

    public func recordFleetIdentity(_ identity: DaemonIdentity, destination: String) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE fleetHost SET daemonId = ?, name = ? WHERE destination = ?",
                arguments: [identity.id.uuidString.lowercased(), identity.name, destination]
            )
        }
    }

    @discardableResult
    public func insert(_ ref: RemoteTaskRef) throws -> RemoteTaskRef {
        try writer.write { db in
            var ref = ref
            try ref.insert(db)
            return ref
        }
    }

    public func remoteTasks(originChatId: Int64) throws -> [RemoteTaskRef] {
        try writer.read { db in try RemoteTaskRef.filter(Column("originChatId") == originChatId).order(Column("id")).fetchAll(db) }
    }

    public func remoteTasks(destination: String) throws -> [RemoteTaskRef] {
        try writer.read { db in try RemoteTaskRef.filter(Column("destination") == destination).order(Column("id")).fetchAll(db) }
    }

    public func remoteTask(daemonId: DaemonID, taskId: Int64) throws -> RemoteTaskRef? {
        try writer.read { db in
            try RemoteTaskRef.fetchOne(
                db, sql: "SELECT * FROM remoteTask WHERE lower(daemonId) = ? AND remoteTaskId = ?", arguments: [daemonId.uuidString.lowercased(), taskId]
            )
        }
    }

    public func setRemoteTaskState(id: Int64, state: String?) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE remoteTask SET lastState = ? WHERE id = ?", arguments: [state, id])
        }
    }

    public func save(_ origin: TaskOrigin) throws {
        try writer.write { db in
            var origin = origin
            try origin.insert(db)
        }
    }

    public func taskOrigin(taskId: Int64) throws -> TaskOrigin? {
        try writer.read { db in try TaskOrigin.filter(Column("taskId") == taskId).fetchOne(db) }
    }
}

public struct RemoteDraftTarget: Sendable, Hashable {
    public var projectId: Int64
    public var projectName: String
    public var destination: String
}

extension AppDatabase {
    public func remoteDraftTarget(chatId: Int64, draftId: String?) throws -> RemoteDraftTarget? {
        try writer.read { db in
            let row = try Row.fetchOne(db, sql: """
                SELECT json_extract(text, '$.projectId') AS projectId, json_extract(text, '$.projectName') AS projectName,
                       json_extract(text, '$.host') AS host
                FROM chatMessage
                WHERE taskId = ? AND kind = ? AND ifnull(json_extract(text, '$.draftId'), '') = ?
                ORDER BY id DESC LIMIT 1
                """, arguments: [chatId, ChatMessageKind.specDraft.rawValue, draftId ?? ""])
            guard let row, let projectId: Int64 = row["projectId"], let host: String = row["host"] else { return nil }
            return RemoteDraftTarget(projectId: projectId, projectName: row["projectName"] ?? "Project \(projectId)", destination: host)
        }
    }
}
