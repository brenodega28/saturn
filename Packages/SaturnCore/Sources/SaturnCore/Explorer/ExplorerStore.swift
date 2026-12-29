import Foundation
import GRDB

struct ExplorerSave: Sendable {
    var snapshot: ExplorerSnapshot
    var written: [ExplorerItem]
    var mapUpdates: [ExplorerItem]
    var deletions: [String]
}

extension AppDatabase {
    public func explorerSnapshot(projectId: Int64) throws -> ExplorerSnapshot? {
        try writer.read { db in try ExplorerSnapshot.fetchOne(db, key: projectId) }
    }

    public func explorerItems(projectId: Int64) throws -> [ExplorerItem] {
        try writer.read { db in
            try ExplorerItem.filter(Column("projectId") == projectId).order(Column("id")).fetchAll(db)
        }
    }

    func commitExplorer(_ save: ExplorerSave) throws {
        try writer.write { db in
            let projectId = save.snapshot.projectId
            if !save.deletions.isEmpty {
                try ExplorerItem
                    .filter(Column("projectId") == projectId && save.deletions.contains(Column("id")))
                    .deleteAll(db)
            }
            for item in save.written + save.mapUpdates {
                try item.save(db)
            }
            try save.snapshot.save(db)
        }
    }
}
