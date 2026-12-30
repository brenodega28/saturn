import Foundation
import GRDB

enum LegacyReplicaTables {
    static func add(_ db: Database) throws {
        guard try db.tableExists("chatMessage"),
              try !db.tableExists("leadMessage"),
              try !db.viewExists("leadMessage") else { return }
        let columns = try db.columns(in: "chatMessage").map(\.name)
        let projection = columns.map { column -> String in
            if column == "kind" {
                return "CASE \"kind\" WHEN 'agent' THEN 'lead' ELSE \"kind\" END AS \"kind\""
            }
            return "\"\(column)\""
        }.joined(separator: ", ")
        try db.execute(sql: "CREATE VIEW leadMessage AS SELECT \"id\" AS rowid, \(projection) FROM chatMessage")
    }
}
