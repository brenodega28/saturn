import Foundation
import GRDB

public struct EnvVariable: Codable, Sendable, Hashable {
    public var name: String
    public var hasValue: Bool
    public var requested: Bool
    public var requestedBy: String?
    public var reason: String?
    public var requestedAt: Date?
    public var touchedAt: Date?

    public init(
        name: String, hasValue: Bool, requested: Bool = false, requestedBy: String? = nil, reason: String? = nil, requestedAt: Date? = nil,
        touchedAt: Date? = nil
    ) {
        self.name = name
        self.hasValue = hasValue
        self.requested = requested
        self.requestedBy = requestedBy
        self.reason = reason
        self.requestedAt = requestedAt
        self.touchedAt = touchedAt
    }
}

public struct ProjectEnvironmentMetadata: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "projectEnvVariable"

    public var projectId: Int64
    public var name: String
    public var requested: Bool
    public var requestedBy: String?
    public var reason: String?
    public var requestedAt: Date?
    public var touchedAt: Date?

    public init(
        projectId: Int64, name: String, requested: Bool = false, requestedBy: String? = nil, reason: String? = nil, requestedAt: Date? = nil,
        touchedAt: Date? = nil
    ) {
        self.projectId = projectId
        self.name = name
        self.requested = requested
        self.requestedBy = requestedBy
        self.reason = reason
        self.requestedAt = requestedAt
        self.touchedAt = touchedAt
    }

    func variable(hasValue: Bool) -> EnvVariable {
        EnvVariable(
            name: name, hasValue: hasValue, requested: requested, requestedBy: requestedBy, reason: reason, requestedAt: requestedAt,
            touchedAt: touchedAt
        )
    }
}

public struct ProjectEnvironment: Sendable {
    public let store: any ProjectEnvironmentStore
    public let database: AppDatabase

    public init(store: any ProjectEnvironmentStore, database: AppDatabase) {
        self.store = store
        self.database = database
    }

    public func list(projectId: Int64) throws -> [EnvVariable] {
        let names = Set(try store.names(projectId: projectId))
        let metadata = Dictionary(uniqueKeysWithValues: try database.envMetadata(projectId: projectId).map { ($0.name, $0) })
        return names.union(metadata.keys).sorted().map { name in
            (metadata[name] ?? ProjectEnvironmentMetadata(projectId: projectId, name: name)).variable(hasValue: names.contains(name))
        }
    }

    public func request(projectId: Int64, name: String, reason: String, requestedBy: String?, at date: Date = .now) throws -> EnvVariable {
        try ProjectEnvironmentName.validate(name)
        let metadata = try database.recordEnvRequest(projectId: projectId, name: name, reason: reason, requestedBy: requestedBy, at: date)
        return metadata.variable(hasValue: try hasValue(name, projectId: projectId))
    }

    public func touch(projectId: Int64, name: String, at date: Date = .now) throws -> EnvVariable {
        try ProjectEnvironmentName.validate(name)
        let hasValue = try hasValue(name, projectId: projectId)
        let metadata = try database.touchEnv(projectId: projectId, name: name, hasValue: hasValue, at: date)
        return metadata.variable(hasValue: hasValue)
    }

    public func values(projectId: Int64) -> [String: String] {
        (try? store.variables(projectId: projectId)) ?? [:]
    }

    public func redactor(projectId: Int64) -> OutputRedactor {
        OutputRedactor(values: values(projectId: projectId))
    }

    private func hasValue(_ name: String, projectId: Int64) throws -> Bool {
        try store.variables(projectId: projectId)[name] != nil
    }
}

extension AppDatabase {
    static let projectEnvironmentMigrationName = "project-env-variables"

    static func createProjectEnvironmentTable(_ db: Database) throws {
        try db.create(table: ProjectEnvironmentMetadata.databaseTableName) { t in
            t.column("projectId", .integer).notNull().references("project", onDelete: .cascade)
            t.column("name", .text).notNull()
            t.column("requested", .boolean).notNull().defaults(to: false)
            t.column("requestedBy", .text)
            t.column("reason", .text)
            t.column("requestedAt", .datetime)
            t.column("touchedAt", .datetime)
            t.primaryKey(["projectId", "name"])
        }
    }

    public func envMetadata(projectId: Int64) throws -> [ProjectEnvironmentMetadata] {
        try writer.read { db in
            try ProjectEnvironmentMetadata.filter(Column("projectId") == projectId).order(Column("name")).fetchAll(db)
        }
    }

    @discardableResult
    public func recordEnvRequest(projectId: Int64, name: String, reason: String, requestedBy: String?, at date: Date = .now) throws
        -> ProjectEnvironmentMetadata
    {
        try writer.write { db in
            var metadata = try Self.envMetadata(projectId: projectId, name: name, db: db)
            metadata.requested = true
            metadata.reason = reason
            metadata.requestedBy = requestedBy
            metadata.requestedAt = date
            try metadata.save(db)
            return metadata
        }
    }

    @discardableResult
    public func touchEnv(projectId: Int64, name: String, hasValue: Bool, at date: Date = .now) throws -> ProjectEnvironmentMetadata {
        try writer.write { db in
            var metadata = try Self.envMetadata(projectId: projectId, name: name, db: db)
            guard hasValue else {
                _ = try metadata.delete(db)
                return metadata
            }
            metadata.requested = false
            metadata.touchedAt = date
            try metadata.save(db)
            return metadata
        }
    }

    private static func envMetadata(projectId: Int64, name: String, db: Database) throws -> ProjectEnvironmentMetadata {
        try ProjectEnvironmentMetadata.fetchOne(db, key: ["projectId": projectId, "name": name])
            ?? ProjectEnvironmentMetadata(projectId: projectId, name: name)
    }
}
