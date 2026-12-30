import Foundation
import GRDB
import Synchronization

public struct ReplicaState: Codable, Sendable, Hashable {
    public var daemonID: DaemonID
    public var seq: Int64
}

public final class ReplicaDatabase: Sendable {
    private static let stateTable = "_saturnReplicaState"
    private static let createStateTableSQL = """
        CREATE TABLE IF NOT EXISTS _saturnReplicaState (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            daemonID TEXT NOT NULL,
            seq INTEGER NOT NULL
        )
        """

    public let url: URL
    public let stateURL: URL
    public let daemonID: DaemonID
    public let database: AppDatabase
    private let pool: DatabasePool
    private let columnCache = Mutex<[String: Set<String>?]>([:])
    private let cachedState: Mutex<ReplicaState?>
    private let stateTableReady = Mutex<Bool>(false)

    public init(url: URL, stateURL: URL, daemonID: DaemonID) throws {
        self.url = url
        self.stateURL = stateURL
        self.daemonID = daemonID
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let isNew = !FileManager.default.fileExists(atPath: url.path)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = false
        let pool = try DatabasePool(path: url.path, configuration: configuration)
        if isNew {
            try? FileManager.default.removeItem(at: stateURL)
            _ = try AppDatabase(pool)
        }
        try pool.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
            try db.execute(sql: "PRAGMA query_only = 1")
        }
        self.pool = pool
        self.database = AppDatabase(replicaWriter: pool)
        let loaded = Self.loadInitialState(from: pool, stateURL: stateURL, daemonID: daemonID)
        self.cachedState = Mutex(loaded.state)
        self.stateTableReady.withLock { $0 = loaded.hasTable }
    }

    public var state: ReplicaState? {
        cachedState.withLock { $0 }
    }

    public var seq: Int64? { state?.seq }

    public var schema: String? {
        try? pool.read { db in
            try String.fetchOne(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid DESC LIMIT 1")
        }
    }

    public var isBehindApp: Bool { AppDatabase.isOlderThanApp(schema: schema) }

    private static func loadInitialState(from pool: DatabasePool, stateURL: URL, daemonID: DaemonID) -> (state: ReplicaState?, hasTable: Bool) {
        let dbResult = try? pool.read { db -> (ReplicaState?, Bool) in
            guard try db.tableExists(Self.stateTable) else { return (nil, false) }
            guard let row = try Row.fetchOne(db, sql: "SELECT daemonID, seq FROM \(Self.stateTable) WHERE id = 1"),
                  let idString: String = row["daemonID"],
                  let storedID = UUID(uuidString: idString),
                  storedID == daemonID,
                  let seq: Int64 = row["seq"] else {
                return (nil, true)
            }
            return (ReplicaState(daemonID: storedID, seq: seq), true)
        }
        if let (state, hasTable) = dbResult, hasTable {
            return (state, true)
        }
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(ReplicaState.self, from: data),
              state.daemonID == daemonID else {
            return (nil, false)
        }
        return (state, false)
    }

    private func saveStateFile(seq: Int64) throws {
        let data = try JSONEncoder().encode(ReplicaState(daemonID: daemonID, seq: seq))
        try data.write(to: stateURL, options: .atomic)
    }

    private static func writeState(daemonID: DaemonID, seq: Int64, _ db: Database) throws {
        try db.cachedStatement(sql: "INSERT OR REPLACE INTO \(Self.stateTable) (id, daemonID, seq) VALUES (1, ?, ?)")
            .execute(arguments: [daemonID.uuidString, seq])
    }

    private func writing<T>(_ work: (Database) throws -> T) throws -> T {
        try pool.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA query_only = 0")
            defer { try? db.execute(sql: "PRAGMA query_only = 1") }
            return try work(db)
        }
    }

    public func applySnapshot(file: URL, seq: Int64) throws {
        var configuration = Configuration()
        configuration.readonly = true
        let source = try DatabaseQueue(path: file.path, configuration: configuration)
        try writing { db in
            try source.read { sourceDb in try sourceDb.backup(to: db) }
            db.clearSchemaCache()
            try db.inTransaction {
                try db.execute(sql: Self.createStateTableSQL)
                try Self.writeState(daemonID: daemonID, seq: seq, db)
                try db.notifyChanges(in: .fullDatabase)
                return .commit
            }
        }
        try source.close()
        columnCache.withLock { $0.removeAll() }
        stateTableReady.withLock { $0 = true }
        cachedState.withLock { $0 = ReplicaState(daemonID: daemonID, seq: seq) }
        try saveStateFile(seq: seq)
    }

    public func apply(_ changes: [RowChange], seq: Int64) throws {
        var localColumns = columnCache.withLock { $0 }
        let needsTable = stateTableReady.withLock { !$0 }
        try writing { db in
            try db.inTransaction {
                var insertSQLCache: [String: String] = [:]
                for change in changes {
                    try Self.apply(change, db, columnCache: &localColumns, insertSQLCache: &insertSQLCache)
                }
                if needsTable {
                    try db.execute(sql: Self.createStateTableSQL)
                }
                try Self.writeState(daemonID: daemonID, seq: seq, db)
                return .commit
            }
        }
        columnCache.withLock { $0 = localColumns }
        if needsTable { stateTableReady.withLock { $0 = true } }
        cachedState.withLock { $0 = ReplicaState(daemonID: daemonID, seq: seq) }
    }

    static func apply(_ change: RowChange, _ db: Database) throws {
        var localColumns: [String: Set<String>?] = [:]
        var insertSQLCache: [String: String] = [:]
        try apply(change, db, columnCache: &localColumns, insertSQLCache: &insertSQLCache)
    }

    private static func apply(
        _ change: RowChange,
        _ db: Database,
        columnCache: inout [String: Set<String>?],
        insertSQLCache: inout [String: String]
    ) throws {
        let known: Set<String>
        if let cached = columnCache[change.table] {
            guard let existing = cached else { return }
            known = existing
        } else if try db.tableExists(change.table) {
            let set = Set(try db.columns(in: change.table).map(\.name))
            columnCache[change.table] = set
            known = set
        } else {
            columnCache[change.table] = .some(nil)
            return
        }

        let table = change.table.quotedDatabaseIdentifier
        switch change.op {
        case .delete:
            try db.cachedStatement(sql: "DELETE FROM \(table) WHERE rowid = ?").execute(arguments: [change.rowID])
        case .upsert:
            guard let row = change.row else { return }
            let columns = row.keys.filter(known.contains).sorted()
            let cacheKey = "\(change.table)\0\(columns.joined(separator: "\0"))"
            let sql: String
            if let cachedSQL = insertSQLCache[cacheKey] {
                sql = cachedSQL
            } else {
                let names = (["rowid"] + columns.map(\.quotedDatabaseIdentifier)).joined(separator: ", ")
                let placeholders = Array(repeating: "?", count: columns.count + 1).joined(separator: ", ")
                sql = "INSERT OR REPLACE INTO \(table) (\(names)) VALUES (\(placeholders))"
                insertSQLCache[cacheKey] = sql
            }
            var values: [DatabaseValue] = []
            values.reserveCapacity(columns.count + 1)
            values.append(change.rowID.databaseValue)
            for column in columns {
                values.append(row[column]?.databaseValue ?? .null)
            }
            try db.cachedStatement(sql: sql).execute(arguments: StatementArguments(values))
        }
    }

    public func close() throws {
        if let seq = cachedState.withLock({ $0?.seq }) {
            try? saveStateFile(seq: seq)
        }
        try pool.close()
    }

    public static func remove(at url: URL, stateURL: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
        try? FileManager.default.removeItem(at: stateURL)
    }
}
