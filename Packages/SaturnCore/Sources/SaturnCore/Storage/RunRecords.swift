import Foundation
import GRDB

public struct ProjectSettings: Sendable, Hashable, Codable {
    public var maxConcurrentAgents: Int
    public var setupScript: String
    public var basePort: Int?
    public var idleCleanupMinutes: Int
    public var setupTimeoutMinutes: Int
    public var reviewCapacity: Int
    public var runCommand: String
    public var oversightMinutes: Int

    public init(
        maxConcurrentAgents: Int = 4,
        setupScript: String = "",
        basePort: Int? = nil,
        idleCleanupMinutes: Int = 10,
        setupTimeoutMinutes: Int = 10,
        reviewCapacity: Int = 3,
        runCommand: String = "",
        oversightMinutes: Int = 15
    ) {
        self.oversightMinutes = oversightMinutes
        self.runCommand = runCommand
        self.oversightMinutes = oversightMinutes
        self.reviewCapacity = reviewCapacity
        self.setupTimeoutMinutes = setupTimeoutMinutes
        self.maxConcurrentAgents = AgentLimits.clamp(maxConcurrentAgents)
        self.setupScript = setupScript
        self.basePort = basePort
        self.idleCleanupMinutes = idleCleanupMinutes
    }

    public init(from decoder: Decoder) throws {
        let defaults = ProjectSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.maxConcurrentAgents = AgentLimits.clamp(try container.decodeIfPresent(Int.self, forKey: .maxConcurrentAgents) ?? defaults.maxConcurrentAgents)
        self.setupScript = try container.decodeIfPresent(String.self, forKey: .setupScript) ?? ""
        self.basePort = try container.decodeIfPresent(Int.self, forKey: .basePort)
        self.idleCleanupMinutes = try container.decodeIfPresent(Int.self, forKey: .idleCleanupMinutes) ?? defaults.idleCleanupMinutes
        self.setupTimeoutMinutes = try container.decodeIfPresent(Int.self, forKey: .setupTimeoutMinutes) ?? defaults.setupTimeoutMinutes
        self.reviewCapacity = try container.decodeIfPresent(Int.self, forKey: .reviewCapacity) ?? defaults.reviewCapacity
        self.runCommand = try container.decodeIfPresent(String.self, forKey: .runCommand) ?? ""
        self.oversightMinutes = try container.decodeIfPresent(Int.self, forKey: .oversightMinutes) ?? defaults.oversightMinutes
    }
}

public enum RunStepStatus: String, Codable, Sendable, CaseIterable {
    case running
    case waitingOnYou
    case succeeded
    case failed
    case cancelled
    case interrupted
}

public struct RunStep: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "runStep"

    public var id: Int64?
    public var runId: Int64
    public var stepId: String
    public var iteration: Int
    public var status: RunStepStatus
    public var outcome: String?
    public var output: String?
    public var input: String?
    public var costUSD: Double
    public var startedAt: Date
    public var endedAt: Date?

    public init(
        id: Int64? = nil, runId: Int64, stepId: String, iteration: Int = 1, status: RunStepStatus,
        outcome: String? = nil, output: String? = nil, input: String? = nil, costUSD: Double = 0,
        startedAt: Date, endedAt: Date? = nil
    ) {
        self.id = id
        self.runId = runId
        self.stepId = stepId
        self.iteration = iteration
        self.status = status
        self.outcome = outcome
        self.output = output
        self.input = input
        self.costUSD = costUSD
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let runId = Column(CodingKeys.runId)
        public static let stepId = Column(CodingKeys.stepId)
        public static let iteration = Column(CodingKeys.iteration)
        public static let status = Column(CodingKeys.status)
        public static let startedAt = Column(CodingKeys.startedAt)
    }
}

public enum PinStatus: String, Codable, Sendable, CaseIterable {
    case open
    case approved
    case changeRequested = "change_requested"
}

public enum PinSide: String, Codable, Sendable, CaseIterable {
    case new
    case old
}

public struct Pin: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "pin"

    public var id: Int64?
    public var runId: Int64
    public var agentId: Int64?
    public var file: String
    public var startLine: Int
    public var endLine: Int
    public var side: PinSide
    public var byUser: Bool
    public var title: String
    public var tags: [String]
    public var explanation: String
    public var status: PinStatus
    public var response: String?
    public var confidence: Double?
    public var category: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: Int64? = nil, runId: Int64, agentId: Int64?, file: String, startLine: Int, endLine: Int,
        side: PinSide = .new, byUser: Bool = false,
        title: String, tags: [String] = [], explanation: String, status: PinStatus = .open,
        response: String? = nil, confidence: Double? = nil, category: String? = nil, createdAt: Date, updatedAt: Date
    ) {
        self.confidence = confidence
        self.category = category
        self.side = side
        self.byUser = byUser
        self.id = id
        self.runId = runId
        self.agentId = agentId
        self.file = file
        self.startLine = startLine
        self.endLine = endLine
        self.title = title
        self.tags = tags
        self.explanation = explanation
        self.status = status
        self.response = response
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let runId = Column(CodingKeys.runId)
        public static let status = Column(CodingKeys.status)
    }
}

public enum EvidenceKind: String, Codable, Sendable, CaseIterable {
    case screenshot
    case recording
    case benchmark
    case log
}

public struct Evidence: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "evidence"

    public var id: Int64?
    public var runId: Int64
    public var agentId: Int64?
    public var kind: EvidenceKind
    public var title: String
    public var file: String
    public var note: String
    public var createdAt: Date

    public init(id: Int64? = nil, runId: Int64, agentId: Int64?, kind: EvidenceKind, title: String, file: String, note: String = "", createdAt: Date) {
        self.id = id
        self.runId = runId
        self.agentId = agentId
        self.kind = kind
        self.title = title
        self.file = file
        self.note = note
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public var url: URL { URL(filePath: file) }
}

public enum ChatRequestKind: String, Codable, Sendable, CaseIterable {
    case question
    case pinReview = "pin_review"
    case approval
    case failure
    case notice
    case loopLimit = "loop_limit"
    case budget
    case gate
    case permission
    case planLimit = "plan_limit"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ChatRequestKind(rawValue: raw) ?? .notice
    }

    static let retiredKinds = ["plan_approval"]

    static func resolveRetired(_ db: Database) throws {
        let kinds = retiredKinds.map { "'\($0)'" }.joined(separator: ", ")
        try db.execute(
            sql: "UPDATE chatRequest SET status = ?, resolvedAt = COALESCE(resolvedAt, ?) WHERE kind IN (\(kinds)) AND status = ?",
            arguments: [ChatRequestState.dismissed.rawValue, Date(), ChatRequestState.open.rawValue]
        )
    }
}

public enum ChatRequestState: String, Codable, Sendable, CaseIterable {
    case open
    case answered
    case dismissed
    case expired
}

public struct ChatRequest: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "chatRequest"

    public var id: Int64?
    public var projectId: Int64
    public var taskId: Int64?
    public var runId: Int64?
    public var agentId: Int64?
    public var kind: ChatRequestKind
    public var title: String
    public var body: String
    public var status: ChatRequestState
    public var response: String?
    public var questions: [HumanQuestion]?
    public var createdAt: Date
    public var resolvedAt: Date?

    public init(
        id: Int64? = nil, projectId: Int64, taskId: Int64? = nil, runId: Int64? = nil, agentId: Int64? = nil, kind: ChatRequestKind,
        title: String, body: String = "", status: ChatRequestState = .open, response: String? = nil,
        questions: [HumanQuestion]? = nil, createdAt: Date, resolvedAt: Date? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.taskId = taskId
        self.runId = runId
        self.agentId = agentId
        self.kind = kind
        self.title = title
        self.body = body
        self.status = status
        self.response = response
        self.questions = questions
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let projectId = Column(CodingKeys.projectId)
        public static let taskId = Column(CodingKeys.taskId)
        public static let runId = Column(CodingKeys.runId)
        public static let status = Column(CodingKeys.status)
        public static let createdAt = Column(CodingKeys.createdAt)
    }
}

extension Chat {
    public enum Columns {
        public static let kind = Column("kind")
        public static let parentChatId = Column("parentChatId")
        public static let closedAt = Column("closedAt")
        public static let projectId = Column("projectId")
        public static let status = Column("status")
        public static let source = Column("source")
        public static let createdAt = Column("createdAt")
        public static let majorTaskId = Column("majorTaskId")
        public static let isMajorTask = Column("isMajorTask")
    }
}

extension Run {
    public enum Columns {
        public static let projectId = Column("projectId")
        public static let taskId = Column("taskId")
        public static let status = Column("status")
        public static let startedAt = Column("startedAt")
    }

    public var isActive: Bool {
        [.pending, .running, .waitingOnYou, .paused, .interrupted, .queuedToMerge].contains(status)
    }
}

extension AppDatabase {
    public func effectiveExpectations(runId: Int64) throws -> EffectiveExpectations? {
        let text = try writer.read { db in
            try String.fetchOne(db, sql: "SELECT effectiveExpectations FROM run WHERE id = ?", arguments: [runId])
        }
        return try text.map { try CommandCoding.decoder.decode(EffectiveExpectations.self, from: Data($0.utf8)) }
    }

    public func setEffectiveExpectations(_ expectations: EffectiveExpectations?, runId: Int64) throws {
        let text = try expectations.map { String(decoding: try CommandCoding.encoder.encode($0), as: UTF8.self) }
        try writer.write { db in
            try db.execute(sql: "UPDATE run SET effectiveExpectations = ? WHERE id = ?", arguments: [text, runId])
        }
    }
}

public struct RunEvalTags: Sendable, Hashable {
    public var outcome: EvalOutcome?
    public var configTag: EvalConfigTag?

    public init(outcome: EvalOutcome? = nil, configTag: EvalConfigTag? = nil) {
        self.outcome = outcome
        self.configTag = configTag
    }

    init(row: Row) {
        self.outcome = (row["evalOutcome"] as String?).flatMap(EvalOutcome.init(rawValue:))
        self.configTag = (row["configTag"] as String?).flatMap { try? JSONDecoder().decode(EvalConfigTag.self, from: Data($0.utf8)) }
    }

    static func encode(_ tag: EvalConfigTag) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(tag), as: UTF8.self)
    }
}

extension AppDatabase {
    public func evalTags(runId: Int64) throws -> RunEvalTags {
        try writer.read { db in
            try Row.fetchOne(db, sql: "SELECT evalOutcome, configTag FROM run WHERE id = ?", arguments: [runId]).map(RunEvalTags.init(row:)) ?? RunEvalTags()
        }
    }

    public func evalTags(runIds: [Int64]) throws -> [Int64: RunEvalTags] {
        guard !runIds.isEmpty else { return [:] }
        return try writer.read { db in
            let placeholders = Array(repeating: "?", count: runIds.count).joined(separator: ",")
            let rows = try Row.fetchAll(db, sql: "SELECT id, evalOutcome, configTag FROM run WHERE id IN (\(placeholders))", arguments: StatementArguments(runIds))
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"] as Int64, RunEvalTags(row: $0)) })
        }
    }

    public func setConfigTag(_ tag: EvalConfigTag, runId: Int64) throws {
        let text = try RunEvalTags.encode(tag)
        try writer.write { db in
            try db.execute(sql: "UPDATE run SET configTag = ? WHERE id = ? AND configTag IS NULL", arguments: [text, runId])
        }
    }
}
