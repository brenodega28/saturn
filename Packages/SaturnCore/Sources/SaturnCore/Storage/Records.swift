import Foundation
import GRDB

public struct Project: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "project"

    public var id: Int64?
    public var name: String
    public var path: String
    public var host: String?
    public var isOpen: Bool
    public var createdAt: Date
    public var lastOpenedAt: Date
    public var settings: ProjectSettings
    public var kind: ProjectKind
    public var rootCommit: String?

    public init(
        id: Int64? = nil, name: String, path: String, host: String? = nil, isOpen: Bool, createdAt: Date, lastOpenedAt: Date,
        settings: ProjectSettings = ProjectSettings(), kind: ProjectKind = .project, rootCommit: String? = nil
    ) {
        self.id = id
        self.rootCommit = rootCommit
        self.kind = kind
        self.name = name
        self.path = path
        self.host = host
        self.isOpen = isOpen
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
        self.settings = settings
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    public var isRemote: Bool { host != nil }

    public var isGlobal: Bool { kind == .global }

    public var location: String {
        host.map { "\(SSHDestination.displayName($0)):\(path)" } ?? path
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    enum CodingKeys: String, CodingKey {
        case id, name, path, host, isOpen, createdAt, lastOpenedAt, settings, kind, rootCommit
    }

    public enum Columns {
        public static let path = Column(CodingKeys.path)
        public static let host = Column(CodingKeys.host)
        public static let name = Column(CodingKeys.name)
        public static let isOpen = Column(CodingKeys.isOpen)
        public static let lastOpenedAt = Column(CodingKeys.lastOpenedAt)
        public static let kind = Column(CodingKeys.kind)
        public static let rootCommit = Column(CodingKeys.rootCommit)
    }
}

extension Project {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(Int64.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            path: try container.decode(String.self, forKey: .path),
            host: try container.decodeIfPresent(String.self, forKey: .host),
            isOpen: try container.decode(Bool.self, forKey: .isOpen),
            createdAt: try container.decode(Date.self, forKey: .createdAt),
            lastOpenedAt: try container.decode(Date.self, forKey: .lastOpenedAt),
            settings: try container.decode(ProjectSettings.self, forKey: .settings),
            kind: try container.decodeIfPresent(ProjectKind.self, forKey: .kind) ?? .project,
            rootCommit: try container.decodeIfPresent(String.self, forKey: .rootCommit)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(path, forKey: .path)
        try container.encodeIfPresent(host, forKey: .host)
        try container.encode(isOpen, forKey: .isOpen)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(lastOpenedAt, forKey: .lastOpenedAt)
        try container.encode(settings, forKey: .settings)
        if kind != .project { try container.encode(kind, forKey: .kind) }
        if let rootCommit { try container.encode(rootCommit, forKey: .rootCommit) }
    }
}

public enum ProjectKind: String, Codable, Sendable, CaseIterable {
    case project
    case global
    case eval
}

public enum ChatSource: String, Codable, Sendable, CaseIterable {
    case chat
}

public enum ChatStatus: String, Codable, Sendable, CaseIterable {
    case incoming
    case running
    case waitingOnYou
    case done
    case failed
    case dismissed
}

public enum ChatEffort: String, Codable, Sendable, CaseIterable {
    case low
    case medium
    case high
}

public enum PlanMode: String, Codable, Sendable, CaseIterable {
    case spec
    case vibe
    case auto

    public var title: String {
        switch self {
        case .spec: "Spec"
        case .vibe: "Vibe"
        case .auto: "Auto"
        }
    }

    public var pickerLabel: String { "Development: \(title)" }
}

public enum GrillLevel: String, Codable, Sendable, CaseIterable {
    case low
    case standard = "default"
    case high

    public var title: String {
        switch self {
        case .low: "Low"
        case .standard: "Default"
        case .high: "High"
        }
    }
}

public enum RequestCloseReason: String, Codable, Sendable, CaseIterable {
    case done
    case dropped
    case archived

    public var title: String {
        switch self {
        case .done: "Resolved"
        case .dropped: "Closed"
        case .archived: "Archived"
        }
    }
}

public enum RequestKind: String, Codable, Sendable, CaseIterable {
    case chat
    case task
}

public struct Chat: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "task"

    public var id: Int64?
    public var projectId: Int64
    public var title: String
    public var body: String
    public var source: ChatSource
    public var status: ChatStatus
    public var labels: [String]
    public var closedAt: Date?
    public var closeReason: RequestCloseReason?
    public var finishedAt: Date?
    public var viewedAt: Date?
    public var chatModel: String?
    public var chatEffort: ChatEffort?
    public var planMode: PlanMode?
    public var grillLevel: GrillLevel?
    public var autoMerge: Bool
    public var providers: [String]
    public var isOnboarding: Bool
    public var kind: RequestKind
    public var parentChatId: Int64?
    public var dependsOnTaskIds: [Int64]?
    public var lastClearedAt: Date?
    public var stoppedAt: Date?
    public var majorTaskId: Int64?
    public var isMajorTask: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public private(set) var machineDaemonId: String?

    public init(
        id: Int64? = nil, projectId: Int64, title: String, body: String, source: ChatSource,
        status: ChatStatus, labels: [String] = [], closedAt: Date? = nil, closeReason: RequestCloseReason? = nil,
        finishedAt: Date? = nil, viewedAt: Date? = nil, chatModel: String? = nil, chatEffort: ChatEffort? = nil,
        planMode: PlanMode? = nil, grillLevel: GrillLevel? = nil, autoMerge: Bool = false,
        providers: [String] = [], isOnboarding: Bool = false, kind: RequestKind = .chat, parentChatId: Int64? = nil, dependsOnTaskIds: [Int64]? = nil,
        majorTaskId: Int64? = nil, isMajorTask: Bool = false, createdAt: Date, updatedAt: Date
    ) {
        self.majorTaskId = majorTaskId
        self.isMajorTask = isMajorTask
        self.dependsOnTaskIds = dependsOnTaskIds
        self.planMode = planMode
        self.grillLevel = grillLevel
        self.autoMerge = autoMerge
        self.providers = providers
        self.kind = kind
        self.parentChatId = parentChatId
        self.isOnboarding = isOnboarding
        self.viewedAt = viewedAt
        self.chatModel = chatModel
        self.chatEffort = chatEffort
        self.closedAt = closedAt
        self.closeReason = closeReason
        self.finishedAt = finishedAt
        self.labels = labels
        self.id = id
        self.projectId = projectId
        self.title = title
        self.body = body
        self.source = source
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isClosed: Bool { closedAt != nil }
    public var isFinished: Bool { finishedAt != nil && closedAt == nil }
    public var isTask: Bool { kind == .task }
    public var isMainChat: Bool { kind == .chat }
    public var isArchived: Bool { closeReason == .archived }
    public var canClear: Bool { isMainChat && !isArchived }
    public var hasClearedHistory: Bool { lastClearedAt != nil }
    public var isStopped: Bool { stoppedAt != nil }
    public var effectivePlanMode: PlanMode { planMode ?? .spec }
    public var effectiveGrillLevel: GrillLevel { grillLevel ?? .standard }
    public var agentProviders: [AgentProvider] { providers.compactMap(AgentProvider.init(wireId:)) }

    enum CodingKeys: String, CodingKey {
        case id, projectId, title, body, source, status, labels, closedAt, closeReason, finishedAt, viewedAt
        case chatModel = "chatModel", chatEffort = "chatEffort"
        case planMode, grillLevel, autoMerge, providers
        case isOnboarding, kind, parentChatId, dependsOnTaskIds, lastClearedAt, stoppedAt, majorTaskId, isMajorTask, createdAt, updatedAt
    }

    private enum ReadOnlyKeys: String, CodingKey {
        case machineDaemonId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int64.self, forKey: .id)
        projectId = try container.decode(Int64.self, forKey: .projectId)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        source = try container.decode(ChatSource.self, forKey: .source)
        status = try container.decode(ChatStatus.self, forKey: .status)
        labels = try container.decodeIfPresent([String].self, forKey: .labels) ?? []
        closedAt = try container.decodeIfPresent(Date.self, forKey: .closedAt)
        closeReason = try container.decodeIfPresent(RequestCloseReason.self, forKey: .closeReason)
        finishedAt = try container.decodeIfPresent(Date.self, forKey: .finishedAt)
        viewedAt = try container.decodeIfPresent(Date.self, forKey: .viewedAt)
        chatModel = try container.decodeIfPresent(String.self, forKey: .chatModel)
        chatEffort = try container.decodeIfPresent(ChatEffort.self, forKey: .chatEffort)
        planMode = try container.decodeIfPresent(PlanMode.self, forKey: .planMode)
        grillLevel = try container.decodeIfPresent(GrillLevel.self, forKey: .grillLevel)
        autoMerge = try container.decodeIfPresent(Bool.self, forKey: .autoMerge) ?? false
        providers = try container.decodeIfPresent([String].self, forKey: .providers) ?? []
        isOnboarding = try container.decodeIfPresent(Bool.self, forKey: .isOnboarding) ?? false
        kind = try container.decodeIfPresent(RequestKind.self, forKey: .kind) ?? .chat
        parentChatId = try container.decodeIfPresent(Int64.self, forKey: .parentChatId)
        dependsOnTaskIds = try container.decodeIfPresent([Int64].self, forKey: .dependsOnTaskIds)
        lastClearedAt = try container.decodeIfPresent(Date.self, forKey: .lastClearedAt)
        stoppedAt = try container.decodeIfPresent(Date.self, forKey: .stoppedAt)
        majorTaskId = try container.decodeIfPresent(Int64.self, forKey: .majorTaskId)
        isMajorTask = try container.decodeIfPresent(Bool.self, forKey: .isMajorTask) ?? false
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        machineDaemonId = try decoder.container(keyedBy: ReadOnlyKeys.self).decodeIfPresent(String.self, forKey: .machineDaemonId)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public enum RunStatus: String, Codable, Sendable, CaseIterable {
    case pending
    case running
    case waitingOnYou
    case paused
    case interrupted
    case queuedToMerge
    case succeeded
    case failed
    case cancelled
}

public struct Run: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "run"

    public var id: Int64?
    public var projectId: Int64
    public var taskId: Int64
    public var workflow: String
    public var workflowVersion: String?
    public var currentStep: String?
    public var status: RunStatus
    public var outcome: String?
    public var costUSD: Double
    public var startedAt: Date
    public var endedAt: Date?
    public var title: String
    public var workflowSnapshot: String
    public var endAction: String?
    public var lastError: String?
    public var brief: String?
    public var deliveryBranch: String?
    public var baseBranch: String?
    public var mergedAt: Date?
    public var pushedAt: Date?
    public var linesChanged: Int?
    public var filesChanged: Int?

    public init(
        id: Int64? = nil, projectId: Int64, taskId: Int64, workflow: String = Pipeline.id, workflowVersion: String? = nil,
        currentStep: String? = nil, status: RunStatus, outcome: String? = nil, costUSD: Double = 0,
        startedAt: Date, endedAt: Date? = nil, title: String = "", workflowSnapshot: String = "",
        endAction: String? = nil, lastError: String? = nil,
        brief: String? = nil, deliveryBranch: String? = nil, baseBranch: String? = nil, mergedAt: Date? = nil, pushedAt: Date? = nil,
        linesChanged: Int? = nil, filesChanged: Int? = nil
    ) {
        self.linesChanged = linesChanged
        self.filesChanged = filesChanged
        self.brief = brief
        self.deliveryBranch = deliveryBranch
        self.baseBranch = baseBranch
        self.mergedAt = mergedAt
        self.pushedAt = pushedAt
        self.title = title
        self.workflowSnapshot = workflowSnapshot
        self.endAction = endAction
        self.lastError = lastError
        self.id = id
        self.projectId = projectId
        self.taskId = taskId
        self.workflow = workflow
        self.workflowVersion = workflowVersion
        self.currentStep = currentStep
        self.status = status
        self.outcome = outcome
        self.costUSD = costUSD
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public enum AgentStatus: String, Codable, Sendable, CaseIterable {
    case idle
    case working
    case needsInput
    case waiting
    case reviewing
    case paused
    case interrupted
    case stopped
    case takenOver
    case failed

    public var isActive: Bool { busyness <= AgentStatus.waiting.busyness }

    public var busyness: Int {
        switch self {
        case .needsInput: 0
        case .working: 1
        case .reviewing: 2
        case .takenOver: 3
        case .waiting: 4
        case .paused: 5
        case .interrupted: 6
        case .failed: 7
        case .stopped: 8
        case .idle: 9
        }
    }
}

public struct Agent: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "agent"

    public var id: Int64?
    public var projectId: Int64
    public var runId: Int64?
    public var role: String
    public var name: String
    public var step: String?
    public var worktreePath: String?
    public var branch: String?
    public var status: AgentStatus
    public var sessionId: String?
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUSD: Double
    public var isPinned: Bool
    public var model: String
    public var task: String
    public var baseBranch: String?
    public var processID: Int32?
    public var lastError: String?
    public var runStepId: Int64?
    public var readOnly: Bool
    public var planTaskId: String?
    public var port: Int?
    public var archivedAt: Date?
    public var taskId: Int64?
    public var spawnedById: Int64?
    public var sessionCostUSD: Double
    public var sessionOutputTokens: Int
    public var skills: [String]
    public var permissionMode: PermissionMode?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: Int64? = nil, projectId: Int64, runId: Int64? = nil, role: String, name: String, step: String? = nil,
        worktreePath: String? = nil, branch: String? = nil, status: AgentStatus, sessionId: String? = nil,
        inputTokens: Int = 0, outputTokens: Int = 0, cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0,
        costUSD: Double = 0, isPinned: Bool = false, model: String = AgentModel.sonnet.rawValue, task: String = "",
        baseBranch: String? = nil, processID: Int32? = nil, lastError: String? = nil,
        runStepId: Int64? = nil, readOnly: Bool = false, planTaskId: String? = nil,
        port: Int? = nil, archivedAt: Date? = nil, taskId: Int64? = nil, spawnedById: Int64? = nil,
        sessionCostUSD: Double = 0, sessionOutputTokens: Int = 0, skills: [String] = [], permissionMode: PermissionMode? = nil,
        createdAt: Date, updatedAt: Date
    ) {
        self.permissionMode = permissionMode
        self.sessionCostUSD = sessionCostUSD
        self.sessionOutputTokens = sessionOutputTokens
        self.skills = skills
        self.taskId = taskId
        self.spawnedById = spawnedById
        self.port = port
        self.archivedAt = archivedAt
        self.runStepId = runStepId
        self.readOnly = readOnly
        self.planTaskId = planTaskId
        self.id = id
        self.projectId = projectId
        self.runId = runId
        self.role = role
        self.name = name
        self.step = step
        self.worktreePath = worktreePath
        self.branch = branch
        self.status = status
        self.sessionId = sessionId
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
        self.isPinned = isPinned
        self.model = model
        self.task = task
        self.baseBranch = baseBranch
        self.processID = processID
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }

    public var kind: AgentKind? { AgentKind(id: role) }

    public var ownsChat: Bool { kind?.ownsChat == true }

    public var worktreeURL: URL? { worktreePath.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let projectId = Column(CodingKeys.projectId)
        public static let runId = Column(CodingKeys.runId)
        public static let runStepId = Column(CodingKeys.runStepId)
        public static let status = Column(CodingKeys.status)
        public static let createdAt = Column(CodingKeys.createdAt)
    }
}

public struct UsageEntry: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "usage"

    public var id: Int64?
    public var projectId: Int64
    public var runId: Int64?
    public var agentId: Int64?
    public var model: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUSD: Double
    public var recordedAt: Date

    public init(
        id: Int64? = nil, projectId: Int64, runId: Int64? = nil, agentId: Int64? = nil, model: String,
        inputTokens: Int = 0, outputTokens: Int = 0, cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0,
        costUSD: Double, recordedAt: Date
    ) {
        self.id = id
        self.projectId = projectId
        self.runId = runId
        self.agentId = agentId
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
        self.recordedAt = recordedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let costUSD = Column(CodingKeys.costUSD)
        public static let recordedAt = Column(CodingKeys.recordedAt)
    }
}
