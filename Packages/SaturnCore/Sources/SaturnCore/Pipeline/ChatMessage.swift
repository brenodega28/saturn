import Foundation
import GRDB

public enum ChatMessageKind: String, Codable, Sendable, Hashable {
    case user
    case agent
    case proposal
    case note
    case permission
    case specFeedback
    case specDraft
    case setupProposal
    case repoRating

    public init(from decoder: Decoder) throws {
        let id = try decoder.singleValueContainer().decode(String.self)
        guard let kind = id == "lead" ? .agent : Self(rawValue: id) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown message kind “\(id)”"))
        }
        self = kind
    }
}

public enum ProposalStatus: String, Codable, Sendable, Hashable {
    case open
    case starting
    case started
    case dismissed
    case applied
    case denied
}

public enum PermissionCardStatus: String, Codable, Sendable, Hashable {
    case pending
    case allowed
    case allowedOnce
    case allowedForRun
    case denied

    init(_ decision: PermissionDecision) {
        switch decision {
        case .allow: self = .allowed
        case .deny: self = .denied
        }
    }
}

public struct ChatMessage: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "chatMessage"

    public var id: Int64?
    public var projectId: Int64
    public var taskId: Int64
    public var kind: ChatMessageKind
    public var text: String
    public var title: String?
    public var status: ProposalStatus?
    public var runId: Int64?
    public var createdAt: Date
    public var attachments: [StoredChatAttachment]?
    public var permissionRequestId: Int64?
    public var permissionStatus: PermissionCardStatus?
    public var capability: PermissionCapability?
    public var clearedAt: Date?

    public init(
        id: Int64? = nil, projectId: Int64, taskId: Int64, kind: ChatMessageKind, text: String,
        title: String? = nil, status: ProposalStatus? = nil, runId: Int64? = nil, createdAt: Date,
        attachments: [StoredChatAttachment]? = nil, permissionRequestId: Int64? = nil, permissionStatus: PermissionCardStatus? = nil,
        capability: PermissionCapability? = nil, clearedAt: Date? = nil
    ) {
        self.clearedAt = clearedAt
        self.permissionRequestId = permissionRequestId
        self.permissionStatus = permissionStatus
        self.capability = capability
        self.id = id
        self.projectId = projectId
        self.taskId = taskId
        self.kind = kind
        self.text = text
        self.title = title
        self.status = status
        self.runId = runId
        self.createdAt = createdAt
        self.attachments = attachments
    }

    public var storedAttachments: [StoredChatAttachment] { attachments ?? [] }

    public var setupProposal: SetupProposal? {
        guard kind == .setupProposal else { return nil }
        return SetupProposal.decode(json: text)
    }

    public var repoRating: RepoRatingPayload? {
        guard kind == .repoRating else { return nil }
        return RepoRatingPayload.decode(json: text)
    }

    public var specDraft: SpecDraftInfo? {
        guard kind == .specDraft else { return nil }
        return try? JSONDecoder().decode(SpecDraftInfo.self, from: Data(text.utf8))
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let taskId = Column(CodingKeys.taskId)
        public static let projectId = Column(CodingKeys.projectId)
        public static let createdAt = Column(CodingKeys.createdAt)
    }
}

public struct RunProposal: Sendable, Hashable, Codable {
    public var title: String
    public var brief: String

    public init(title: String, brief: String) {
        self.title = title
        self.brief = brief
    }
}

public struct SpecDraftTask: Codable, Sendable, Hashable {
    public var key: String
    public var title: String
    public var brief: String
    public var dependsOn: [String]
    public var workers: [SpecWorker]
    public var taskId: Int64?
    public var status: ChatStatus?
    public var stage: String?

    public init(key: String, title: String, brief: String, dependsOn: [String] = [], workers: [SpecWorker] = []) {
        self.key = key
        self.title = title
        self.brief = brief
        self.dependsOn = dependsOn
        self.workers = workers
    }

    public init(_ task: SpecTask) {
        self.init(key: task.key, title: task.title, brief: task.brief, dependsOn: task.dependsOn, workers: task.workers)
    }
}

public struct SpecDraftInfo: Codable, Sendable, Hashable {
    public var version: Int
    public var criteria: Int
    public var url: String?
    public var reason: String?
    public var draftId: String?
    public var brief: String?
    public var criteriaText: [String]?
    public var projectId: Int64?
    public var projectName: String?
    public var host: String?
    public var workers: [SpecWorker]?
    public var tasks: [SpecDraftTask]?
    public var majorTaskId: Int64?
    public var createdTaskId: Int64?

    public var startedTaskId: Int64? { createdTaskId ?? majorTaskId }

    public init(
        version: Int, criteria: Int, review: SpecReviewStatus, draftId: String? = nil, brief: String? = nil, criteriaText: [String]? = nil,
        target: Project? = nil, workers: [SpecWorker]? = nil, tasks: [SpecDraftTask]? = nil
    ) {
        self.tasks = tasks.flatMap { $0.isEmpty ? nil : $0 }
        self.workers = workers.flatMap { $0.isEmpty ? nil : $0 }
        self.draftId = draftId
        self.projectId = target?.id
        self.projectName = target?.name
        self.host = target?.host
        self.version = version
        self.criteria = criteria
        self.url = review.url
        self.reason = review.reason
        self.brief = brief?.nilIfEmpty
        self.criteriaText = criteriaText
    }

    public init(document: SpecDocument, review: SpecReviewStatus, draftId: String? = nil, target: Project? = nil) {
        let texts = document.acceptanceCriteria.map(\.text)
        self.init(
            version: document.version, criteria: texts.count, review: review, draftId: draftId,
            brief: document.brief, criteriaText: texts.isEmpty ? nil : texts, target: target, workers: document.workers,
            tasks: document.tasks.map(SpecDraftTask.init)
        )
    }

    public var targetLabel: String? {
        projectName.map { name in host.map { "\(name) · SSH · \(SSHDestination.displayName($0))" } ?? name }
    }

    public var hasQuickView: Bool { brief != nil || criteriaText?.isEmpty == false }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public func summary(title: String) -> String {
        let count = "\(criteria) acceptance criteri\(criteria == 1 ? "on" : "a")"
        let page = url.map { "review page \($0)" } ?? "review page not opened: \(reason ?? "unknown reason")"
        return "Spec v\(version) “\(title)” · \(count) · \(page)"
    }
}

extension AppDatabase {
    @discardableResult
    public func insertSpecDraft(projectId: Int64, taskId: Int64, title: String, info: SpecDraftInfo, at date: Date = .now) throws -> ChatMessage {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE chatMessage SET status = ? WHERE taskId = ? AND kind = ? AND status = ? AND ifnull(json_extract(text, '$.draftId'), '') = ?",
                arguments: [ProposalStatus.dismissed.rawValue, taskId, ChatMessageKind.specDraft.rawValue, ProposalStatus.open.rawValue, info.draftId ?? ""]
            )
            var message = ChatMessage(projectId: projectId, taskId: taskId, kind: .specDraft, text: info.json, title: title, status: .open, createdAt: date)
            try message.insert(db)
            try db.execute(sql: "UPDATE task SET updatedAt = ? WHERE id = ?", arguments: [date, taskId])
            return message
        }
    }

    @discardableResult
    public func insertSetupProposal(_ proposal: SetupProposal, projectId: Int64, taskId: Int64, at date: Date = .now) throws -> ChatMessage {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE chatMessage SET status = ? WHERE taskId = ? AND kind = ? AND status = ?",
                arguments: [ProposalStatus.dismissed.rawValue, taskId, ChatMessageKind.setupProposal.rawValue, ProposalStatus.open.rawValue]
            )
            var message = ChatMessage(projectId: projectId, taskId: taskId, kind: .setupProposal, text: proposal.json, title: "Project setup", status: .open, createdAt: date)
            try message.insert(db)
            try db.execute(sql: "UPDATE task SET updatedAt = ? WHERE id = ?", arguments: [date, taskId])
            return message
        }
    }

    public func markSpecDraftStarted(taskId: Int64, runId: Int64?) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE chatMessage SET status = ?, runId = ? WHERE taskId = ? AND kind = ? AND status = ?",
                arguments: [ProposalStatus.started.rawValue, runId, taskId, ChatMessageKind.specDraft.rawValue, ProposalStatus.open.rawValue]
            )
        }
    }

    public func markSpecDraftStarted(chatId: Int64, draftId: String?, runId: Int64?, createdTaskId: Int64?) throws {
        try writer.write { db in
            try db.execute(
                sql: """
                    UPDATE chatMessage SET status = ?, runId = ?, text = CASE WHEN ? IS NULL THEN text ELSE json_set(text, '$.createdTaskId', ?) END
                    WHERE taskId = ? AND kind = ? AND status = ? AND ifnull(json_extract(text, '$.draftId'), '') = ?
                    """,
                arguments: [
                    ProposalStatus.started.rawValue, runId, createdTaskId, createdTaskId,
                    chatId, ChatMessageKind.specDraft.rawValue, ProposalStatus.open.rawValue, draftId ?? "",
                ]
            )
        }
    }

    public func startedSpecDraft(chatId: Int64, draftId: String?) throws -> ChatMessage? {
        try writer.read { db in
            try ChatMessage.fetchOne(db, sql: """
                SELECT * FROM chatMessage WHERE taskId = ? AND kind = ? AND status = ? AND ifnull(json_extract(text, '$.draftId'), '') = ?
                ORDER BY createdAt DESC, id DESC LIMIT 1
                """, arguments: [chatId, ChatMessageKind.specDraft.rawValue, ProposalStatus.started.rawValue, draftId ?? ""])
        }
    }

    @discardableResult
    public func insert(_ message: ChatMessage) throws -> ChatMessage {
        try writer.write { db in
            var message = message
            try message.insert(db)
            try db.execute(sql: "UPDATE task SET updatedAt = ? WHERE id = ?", arguments: [message.createdAt, message.taskId])
            return message
        }
    }

    public func save(_ message: ChatMessage) throws {
        try writer.write { db in try message.update(db) }
    }

    public func chatMessages(taskId: Int64) throws -> [ChatMessage] {
        try allChatMessages(taskId: taskId).filter { $0.clearedAt == nil }
    }

    public func allChatMessages(taskId: Int64) throws -> [ChatMessage] {
        try writer.read { db in
            try ChatMessage
                .filter(ChatMessage.Columns.taskId == taskId)
                .order(ChatMessage.Columns.createdAt, Column("id"))
                .fetchAll(db)
        }
    }

    public func chatMessage(id: Int64) throws -> ChatMessage? {
        try writer.read { db in try ChatMessage.fetchOne(db, key: id) }
    }

    public func permissionCard(requestId: Int64) throws -> ChatMessage? {
        try writer.read { db in
            try ChatMessage.filter(Column("kind") == ChatMessageKind.permission.rawValue && Column("permissionRequestId") == requestId).fetchOne(db)
        }
    }

    public func chatOwner(taskId: Int64) throws -> Agent? {
        try writer.read { db in
            try Agent.filter(Column("taskId") == taskId).order(Column("id")).fetchOne(db)
        }
    }

    public func requestAgents(taskId: Int64) throws -> [Agent] {
        try writer.read { db in
            try Agent.fetchAll(db, sql: """
                SELECT agent.* FROM agent
                WHERE agent.taskId = ?
                   OR agent.runId IN (SELECT id FROM run WHERE run.taskId = ?)
                ORDER BY agent.id
                """, arguments: [taskId, taskId])
        }
    }

    public func spawnedAgents(taskId: Int64) throws -> [Agent] {
        try writer.read { db in
            try Agent.fetchAll(db, sql: """
                SELECT agent.* FROM agent
                WHERE agent.spawnedById IN (
                    SELECT spawner.id FROM agent AS spawner
                    WHERE spawner.taskId = ?
                       OR spawner.runId IN (SELECT id FROM run WHERE run.taskId = ?)
                )
                ORDER BY agent.id
                """, arguments: [taskId, taskId])
        }
    }

    public func previousRunAgents(taskId: Int64) throws -> [Agent] {
        let ownerId = try chatOwner(taskId: taskId)?.id
        var seen = Set<Int64>()
        return try (requestAgents(taskId: taskId) + spawnedAgents(taskId: taskId)).filter { agent in
            guard let id = agent.id, id != ownerId, agent.archivedAt == nil else { return false }
            return seen.insert(id).inserted
        }
    }

    public func previousRunSummary(of agents: [Agent]) -> String {
        "\(agents.count) agent\(agents.count == 1 ? "" : "s") from earlier runs"
    }

    public func closedTasks(projectId: Int64) throws -> [Chat] {
        try writer.read { db in
            try Chat.fetchAll(db, sql: """
                SELECT task.* FROM task
                WHERE task.projectId = ? AND task.closedAt IS NOT NULL
                ORDER BY task.id
                """, arguments: [projectId])
        }
    }

    @discardableResult
    public func setClosed(taskId: Int64, reason: RequestCloseReason?, at date: Date) throws -> Chat? {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE task SET closedAt = ?, closeReason = ?, finishedAt = NULL, updatedAt = ? WHERE id = ?",
                arguments: [reason == nil ? nil : date, reason?.rawValue, date, taskId]
            )
            if reason != nil { try RunOutcome.settle(taskId: taskId, db) }
            return try Chat.fetchOne(db, id: taskId)
        }
    }

    @discardableResult
    public func setFinished(taskId: Int64, at date: Date) throws -> Chat? {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE task SET finishedAt = ?, closedAt = NULL, closeReason = NULL, updatedAt = ? WHERE id = ?",
                arguments: [date, date, taskId]
            )
            return try Chat.fetchOne(db, id: taskId)
        }
    }

    public func runs(taskId: Int64) throws -> [Run] {
        try writer.read { db in
            try Run.filter(Column("taskId") == taskId).order(Column("startedAt"), Column("id")).fetchAll(db)
        }
    }

    public func chats(projectId: Int64) throws -> [Chat] {
        try writer.read { db in
            try Chat.fetchAll(db, sql: """
                SELECT task.* FROM task
                WHERE task.projectId = ?
                  AND (EXISTS (SELECT 1 FROM run WHERE run.taskId = task.id)
                       OR EXISTS (SELECT 1 FROM chatMessage WHERE chatMessage.taskId = task.id)
                       OR EXISTS (SELECT 1 FROM chatRequest WHERE chatRequest.taskId = task.id))
                ORDER BY task.updatedAt DESC, task.id DESC
                """, arguments: [projectId])
        }
    }
}
