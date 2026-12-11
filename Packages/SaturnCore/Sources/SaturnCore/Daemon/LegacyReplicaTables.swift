import Foundation
import GRDB

enum LegacyReplicaTables {
    static func add(_ db: Database) throws {
        guard try db.tableExists("chatMessage"), try !db.tableExists("leadMessage") else { return }
        try db.execute(sql: "CREATE TABLE leadMessage AS SELECT * FROM chatMessage WHERE 0")
        let columns = try db.columns(in: "chatMessage").map(\.name)
        let names = columns.map { "\"\($0)\"" }.joined(separator: ", ")
        let values = columns.map { $0 == "kind" ? "CASE kind WHEN 'agent' THEN 'lead' ELSE kind END" : "\"\($0)\"" }.joined(separator: ", ")
        try db.execute(sql: "INSERT INTO leadMessage (rowid, \(names)) SELECT id, \(values) FROM chatMessage")
    }
}
