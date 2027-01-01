import GRDB

public protocol AutoIDRecord: MutablePersistableRecord {
    var id: Int64? { get set }
}

extension AutoIDRecord {
    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
