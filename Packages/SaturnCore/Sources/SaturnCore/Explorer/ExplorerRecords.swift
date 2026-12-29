import Foundation
import GRDB

public enum ExplorerLevel: String, Codable, Sendable, Hashable, CaseIterable {
    case root, group, item, external
}

public enum ExplorerTone: String, Codable, Sendable, Hashable, CaseIterable {
    case accent, build, done, review, need, neutral
}

public struct ExplorerLink: Codable, Sendable, Hashable {
    public var to: String
    public var label: String?

    public init(to: String, label: String? = nil) {
        self.to = to
        self.label = label
    }
}

public struct ExplorerSnapshot: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "explorerSnapshot"

    public var projectId: Int64
    public var commit: String
    public var generatedAt: Date
    public var model: String
    public var itemCount: Int

    public init(projectId: Int64, commit: String, generatedAt: Date, model: String, itemCount: Int) {
        self.projectId = projectId
        self.commit = commit
        self.generatedAt = generatedAt
        self.model = model
        self.itemCount = itemCount
    }
}

public struct ExplorerItem: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "explorerItem"

    public var projectId: Int64
    public var id: String
    public var parentId: String?
    public var part: String
    public var level: ExplorerLevel
    public var kind: String
    public var kindLabel: String
    public var tone: ExplorerTone
    public var name: String
    public var sub: String?
    public var path: String?
    public var line: Int?
    public var files: [String]
    public var fileHashes: [String: String]
    public var notes: String
    public var page: ExplorerPage
    public var links: [ExplorerLink]
    public var updatedAt: Date

    public init(
        projectId: Int64, id: String, parentId: String? = nil, part: String, level: ExplorerLevel, kind: String, kindLabel: String,
        tone: ExplorerTone, name: String, sub: String? = nil, path: String? = nil, line: Int? = nil, files: [String] = [],
        fileHashes: [String: String] = [:], notes: String = "", page: ExplorerPage = ExplorerPage(), links: [ExplorerLink] = [], updatedAt: Date
    ) {
        self.projectId = projectId
        self.id = id
        self.parentId = parentId
        self.part = part
        self.level = level
        self.kind = kind
        self.kindLabel = kindLabel
        self.tone = tone
        self.name = name
        self.sub = sub
        self.path = path
        self.line = line
        self.files = files
        self.fileHashes = fileHashes
        self.notes = notes
        self.page = page
        self.links = links
        self.updatedAt = updatedAt
    }
}

extension AppDatabase {
    static let explorerMigrationName = "v49-explorer"

    static func createExplorerTables(_ db: Database) throws {
        try db.create(table: ExplorerSnapshot.databaseTableName) { t in
            t.primaryKey("projectId", .integer).references("project", onDelete: .cascade)
            t.column("commit", .text).notNull()
            t.column("generatedAt", .datetime).notNull()
            t.column("model", .text).notNull()
            t.column("itemCount", .integer).notNull()
        }
        try db.create(table: ExplorerItem.databaseTableName) { t in
            t.column("projectId", .integer).notNull().references("project", onDelete: .cascade)
            t.column("id", .text).notNull()
            t.primaryKey(["projectId", "id"])
            t.column("parentId", .text)
            t.column("part", .text).notNull()
            t.column("level", .text).notNull()
            t.column("kind", .text).notNull()
            t.column("kindLabel", .text).notNull()
            t.column("tone", .text).notNull()
            t.column("name", .text).notNull()
            t.column("sub", .text)
            t.column("path", .text)
            t.column("line", .integer)
            t.column("files", .text).notNull()
            t.column("fileHashes", .text).notNull()
            t.column("notes", .text).notNull()
            t.column("page", .text).notNull()
            t.column("links", .text).notNull()
            t.column("updatedAt", .datetime).notNull()
        }
    }
}
