import Foundation
import GRDB

extension EvalOutcome {
    var strength: Int {
        switch self {
        case .closed: 1
        case .failed: 2
        case .mergedFirstTry, .mergedAfterRework: 3
        }
    }

    public var isMerged: Bool { self == .mergedFirstTry || self == .mergedAfterRework }

    func outranks(_ other: EvalOutcome?) -> Bool {
        guard let other else { return true }
        return strength > other.strength
    }
}

enum RunOutcome {
    static let migrationName = "v44-run-eval-tags"

    static func migrate(_ db: Database) throws {
        try db.alter(table: "run") { t in
            t.add(column: "evalOutcome", .text)
            t.add(column: "configTag", .text)
        }
        try backfill(db)
    }

    static func backfill(_ db: Database) throws {
        for runId in try Int64.fetchAll(db, sql: "SELECT id FROM run ORDER BY id") {
            try settle(runId: runId, db)
        }
    }

    static func settle(runId: Int64, _ db: Database) throws {
        guard let derived = try derived(runId: runId, db) else { return }
        let current = try String.fetchOne(db, sql: "SELECT evalOutcome FROM run WHERE id = ?", arguments: [runId]).flatMap(EvalOutcome.init(rawValue:))
        guard derived.outranks(current) else { return }
        try db.execute(sql: "UPDATE run SET evalOutcome = ? WHERE id = ?", arguments: [derived.rawValue, runId])
    }

    static func settle(taskId: Int64, _ db: Database) throws {
        for runId in try Int64.fetchAll(db, sql: "SELECT id FROM run WHERE taskId = ?", arguments: [taskId]) {
            try settle(runId: runId, db)
        }
    }

    static func derived(runId: Int64, _ db: Database) throws -> EvalOutcome? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT run.status AS status, run.mergedAt AS mergedAt, task.closedAt AS closedAt
            FROM run LEFT JOIN task ON task.id = run.taskId WHERE run.id = ?
            """, arguments: [runId]) else { return nil }
        let status = (row["status"] as String?).flatMap(RunStatus.init(rawValue:))
        if (row["mergedAt"] as Date?) != nil {
            return try wasReworked(runId: runId, db) ? .mergedAfterRework : .mergedFirstTry
        }
        if status == .failed { return .failed }
        let active = status.map { Run.activeStatuses.contains($0) } ?? false
        if status == .cancelled || (!active && (row["closedAt"] as Date?) != nil) { return .closed }
        return nil
    }

    static func wasReworked(runId: Int64, _ db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: """
            SELECT EXISTS (
                SELECT 1 FROM runStep WHERE runId = ?
                AND (outcome = ? OR (stepId LIKE ? AND outcome = ?))
            )
            """, arguments: [runId, StepOutcome.changesRequested, DeliveryPipeline.checkPrefix + "%", StepOutcome.failed]) ?? false
    }
}

extension Run {
    static let activeStatuses: Set<RunStatus> = [.pending, .running, .waitingOnYou, .paused, .interrupted, .queuedToMerge]
}
