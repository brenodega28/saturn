import Foundation
import GRDB

public enum EvalRunStore {
    public static let tableName = "evalRun"

    static func migrate(_ db: Database) throws {
        try db.create(table: tableName) { t in
            t.primaryKey("id", .text)
            t.column("state", .text).notNull()
            t.column("startedAt", .datetime).notNull().indexed()
            t.column("endedAt", .datetime)
            t.column("repoPath", .text).notNull()
            t.column("result", .text).notNull()
        }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

extension AppDatabase {
    public func saveEvalRun(_ run: EvalSuiteRun, repoPath: String) throws {
        let result = String(decoding: try EvalRunStore.encoder.encode(run), as: UTF8.self)
        try writer.write { db in
            try db.execute(sql: """
                INSERT INTO evalRun (id, state, startedAt, endedAt, repoPath, result) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET state = excluded.state, endedAt = excluded.endedAt, result = excluded.result
                """, arguments: [run.runID, run.state.rawValue, run.startedAt, run.endedAt, repoPath, result])
        }
    }

    public func evalRun(id: String) throws -> EvalSuiteRun? {
        try writer.read { db in
            try String.fetchOne(db, sql: "SELECT result FROM evalRun WHERE id = ?", arguments: [id])
        }.flatMap { try? EvalRunStore.decoder.decode(EvalSuiteRun.self, from: Data($0.utf8)) }
    }

    public func evalRunRepoPath(id: String) throws -> String? {
        try writer.read { db in try String.fetchOne(db, sql: "SELECT repoPath FROM evalRun WHERE id = ?", arguments: [id]) }
    }

    public func evalRuns() throws -> [EvalSuiteRun] {
        try writer.read { db in
            try String.fetchAll(db, sql: "SELECT result FROM evalRun ORDER BY startedAt DESC, id DESC")
        }.compactMap { try? EvalRunStore.decoder.decode(EvalSuiteRun.self, from: Data($0.utf8)) }
    }

    func evalConfigTag(projectId: Int64) -> EvalConfigTag? {
        let raw = try? writer.read { db in
            try String.fetchOne(db, sql: "SELECT configTag FROM run WHERE projectId = ? AND configTag IS NOT NULL ORDER BY id DESC LIMIT 1", arguments: [projectId])
        }
        guard let raw = raw.flatMap({ $0 }) else { return nil }
        return try? JSONDecoder().decode(EvalConfigTag.self, from: Data(raw.utf8))
    }

    func evalSpend(projectId: Int64) -> Double {
        let total = try? writer.read { db in
            try Double.fetchOne(db, sql: "SELECT SUM(costUSD) FROM usage WHERE projectId = ?", arguments: [projectId])
        }
        return (total ?? nil) ?? 0
    }
}
