import Foundation

public struct LiveRetry: Codable, Sendable, Hashable {
    public var attempt: Int
    public var maxRetries: Int
    public var delayMS: Int
    public var status: Int?
    public var error: String?

    init(_ retry: APIRetry) {
        attempt = retry.attempt
        maxRetries = retry.maxRetries
        delayMS = retry.delayMS
        status = retry.status
        error = retry.error
    }
}

public struct LiveBackgroundJob: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case shell, monitor, agent, other
    }

    public var id: String
    public var kind: Kind
    public var title: String
    public var command: String?
    public var startedAt: Date

    public init(id: String, kind: Kind, title: String, command: String?, startedAt: Date) {
        self.id = id
        self.kind = kind
        self.title = title
        self.command = command
        self.startedAt = startedAt
    }
}

public struct LiveAgent: Codable, Sendable, Hashable {
    public var isRunning = false
    public var isStopping = false
    public var isQueued = false
    public var canResume = false
    public var isSettingUp = false
    public var setupFailed = false
    public var isUpdatingMemory = false
    public var queuedMessages: [String] = []
    public var queuedMessageIds: [Int64] = []
    public var lastOutputAt: Date?
    public var retryingAt: Date?
    public var apiRetry: LiveRetry?
    public var backgroundJobs: [LiveBackgroundJob] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LiveAgent()
        isRunning = try container.decode(.isRunning, or: defaults.isRunning)
        isStopping = try container.decode(.isStopping, or: defaults.isStopping)
        isQueued = try container.decode(.isQueued, or: defaults.isQueued)
        canResume = try container.decode(.canResume, or: defaults.canResume)
        isSettingUp = try container.decode(.isSettingUp, or: defaults.isSettingUp)
        setupFailed = try container.decode(.setupFailed, or: defaults.setupFailed)
        isUpdatingMemory = try container.decode(.isUpdatingMemory, or: defaults.isUpdatingMemory)
        queuedMessages = try container.decode(.queuedMessages, or: defaults.queuedMessages)
        queuedMessageIds = try container.decode(.queuedMessageIds, or: defaults.queuedMessageIds)
        lastOutputAt = try container.decodeIfPresent(Date.self, forKey: .lastOutputAt)
        retryingAt = try container.decodeIfPresent(Date.self, forKey: .retryingAt)
        apiRetry = try container.decodeIfPresent(LiveRetry.self, forKey: .apiRetry)
        backgroundJobs = try container.decodeIfPresent([LiveBackgroundJob].self, forKey: .backgroundJobs) ?? []
    }
}

public struct DaemonEnvironment: Codable, Sendable, Hashable {
    public var gitPath: String?
    public var claudePath: String?
    public var claudeProblem: String?
    public var agyPath: String?
    public var agyProblem: String?
    public var agyModels: [ModelOption]?
    public var agyAccount: String?
    public var agyReady: Bool?
    public var gitProblem: String?
    public var providerMode: ProviderMode?
    public var providerReady: Bool
    public var providerProblem: String?
    public var autoFailover: Bool?
    public var planLimitThreshold: Double?
    public var hostName: String
    public var homeDirectory: String
    public var fileVaultOn: Bool?
    public var report: EnvironmentReport?
    public var dataDirectory: String?
    public var processEnvironment: [String: String] = [:]

    public init(
        gitPath: String? = nil, claudePath: String? = nil, claudeProblem: String? = nil, gitProblem: String? = nil,
        agyPath: String? = nil, agyProblem: String? = nil, agyModels: [ModelOption]? = nil,
        agyAccount: String? = nil, agyReady: Bool? = nil,
        providerMode: ProviderMode? = nil, providerReady: Bool = false, providerProblem: String? = nil,
        autoFailover: Bool? = nil,
        hostName: String = ProcessInfo.processInfo.hostName, homeDirectory: String = NSHomeDirectory(), fileVaultOn: Bool? = nil
    ) {
        self.gitPath = gitPath
        self.claudePath = claudePath
        self.claudeProblem = claudeProblem
        self.agyPath = agyPath
        self.agyProblem = agyProblem
        self.agyModels = agyModels
        self.agyAccount = agyAccount
        self.agyReady = agyReady
        self.gitProblem = gitProblem
        self.providerMode = providerMode
        self.providerReady = providerReady
        self.providerProblem = providerProblem
        self.autoFailover = autoFailover
        self.hostName = hostName
        self.homeDirectory = homeDirectory
        self.fileVaultOn = fileVaultOn
    }

    private enum CodingKeys: String, CodingKey {
        case gitPath, claudePath, claudeProblem, agyPath, agyProblem, agyModels, agyAccount, agyReady
        case gitProblem, providerMode, providerReady, providerProblem, autoFailover, planLimitThreshold
        case hostName, homeDirectory, fileVaultOn, report, dataDirectory, processEnvironment
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        gitPath = try container.decodeIfPresent(String.self, forKey: .gitPath)
        claudePath = try container.decodeIfPresent(String.self, forKey: .claudePath)
        claudeProblem = try container.decodeIfPresent(String.self, forKey: .claudeProblem)
        agyPath = try container.decodeIfPresent(String.self, forKey: .agyPath)
        agyProblem = try container.decodeIfPresent(String.self, forKey: .agyProblem)
        agyModels = try container.decodeIfPresent([ModelOption].self, forKey: .agyModels)
        agyAccount = try container.decodeIfPresent(String.self, forKey: .agyAccount)
        agyReady = try container.decodeIfPresent(Bool.self, forKey: .agyReady)
        gitProblem = try container.decodeIfPresent(String.self, forKey: .gitProblem)
        providerMode = try container.decodeIfPresent(ProviderMode.self, forKey: .providerMode)
        providerReady = try container.decode(.providerReady, or: false)
        providerProblem = try container.decodeIfPresent(String.self, forKey: .providerProblem)
        autoFailover = try container.decodeIfPresent(Bool.self, forKey: .autoFailover)
        planLimitThreshold = try container.decodeIfPresent(Double.self, forKey: .planLimitThreshold)
        hostName = try container.decode(.hostName, or: ProcessInfo.processInfo.hostName)
        homeDirectory = try container.decode(.homeDirectory, or: NSHomeDirectory())
        fileVaultOn = try container.decodeIfPresent(Bool.self, forKey: .fileVaultOn)
        var decodedReport = try container.decodeIfPresent(EnvironmentReport.self, forKey: .report)
        if decodedReport?.agyModels == nil, let agyModels {
            decodedReport?.agyModels = agyModels
        }
        report = decodedReport
        dataDirectory = try container.decodeIfPresent(String.self, forKey: .dataDirectory)
        processEnvironment = try container.decode(.processEnvironment, or: [:])
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(gitPath, forKey: .gitPath)
        try container.encodeIfPresent(claudePath, forKey: .claudePath)
        try container.encodeIfPresent(claudeProblem, forKey: .claudeProblem)
        try container.encodeIfPresent(agyPath, forKey: .agyPath)
        try container.encodeIfPresent(agyProblem, forKey: .agyProblem)
        try container.encodeIfPresent(agyModels, forKey: .agyModels)
        try container.encodeIfPresent(agyAccount, forKey: .agyAccount)
        try container.encodeIfPresent(agyReady, forKey: .agyReady)
        try container.encodeIfPresent(gitProblem, forKey: .gitProblem)
        try container.encodeIfPresent(providerMode, forKey: .providerMode)
        try container.encode(providerReady, forKey: .providerReady)
        try container.encodeIfPresent(providerProblem, forKey: .providerProblem)
        try container.encodeIfPresent(autoFailover, forKey: .autoFailover)
        try container.encodeIfPresent(planLimitThreshold, forKey: .planLimitThreshold)
        try container.encode(hostName, forKey: .hostName)
        try container.encode(homeDirectory, forKey: .homeDirectory)
        try container.encodeIfPresent(fileVaultOn, forKey: .fileVaultOn)
        if var wireReport = report {
            if wireReport.agyModels == agyModels {
                wireReport.agyModels = nil
            }
            try container.encode(wireReport, forKey: .report)
        }
        try container.encodeIfPresent(dataDirectory, forKey: .dataDirectory)
        try container.encode(processEnvironment, forKey: .processEnvironment)
    }
}

public struct LiveState: Codable, Sendable, Hashable {
    public var agents: [Int64: LiveAgent] = [:]
    public var drivingRunIDs: Set<Int64> = []
    public var waitingForCapacity: Set<Int64> = []
    public var apiCooldownUntil: Date?
    public var providerLimits: [String: Date]?
    public var claudeModelVersions: [String: String]?
    public var usageRevision = 0
    public var environment = DaemonEnvironment()
    public var mcpReady = false
    public var startedAt = Date()
    public var mergeQueue: [MergeQueueEntry]? = nil
    public var hostHealth: HostHealth?
    public var finishProgress: [FinishProgress]? = nil
    public var spend: SpendSummary?
    public var planLimits: PlanLimits?
    public var planAlerts: [PlanLimitAlert] = []
    public var planLimitGuards: [PlanLimitGuard] = []
    public var explorers: [String: LiveExplorerRun] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LiveState()
        agents = try container.decode(.agents, or: defaults.agents)
        drivingRunIDs = try container.decode(.drivingRunIDs, or: defaults.drivingRunIDs)
        waitingForCapacity = try container.decode(.waitingForCapacity, or: defaults.waitingForCapacity)
        apiCooldownUntil = try container.decodeIfPresent(Date.self, forKey: .apiCooldownUntil)
        providerLimits = try container.decodeIfPresent([String: Date].self, forKey: .providerLimits)
        claudeModelVersions = try? container.decodeIfPresent([String: String].self, forKey: .claudeModelVersions)
        usageRevision = try container.decode(.usageRevision, or: defaults.usageRevision)
        environment = try container.decode(.environment, or: defaults.environment)
        mcpReady = try container.decode(.mcpReady, or: defaults.mcpReady)
        startedAt = try container.decode(.startedAt, or: defaults.startedAt)
        mergeQueue = try? container.decodeIfPresent([MergeQueueEntry].self, forKey: .mergeQueue)
        spend = try? container.decodeIfPresent(SpendSummary.self, forKey: .spend)
        planLimits = try? container.decodeIfPresent(PlanLimits.self, forKey: .planLimits)
        planAlerts = (try? container.decodeIfPresent([PlanLimitAlert].self, forKey: .planAlerts)) ?? []
        planLimitGuards = (try? container.decodeIfPresent([PlanLimitGuard].self, forKey: .planLimitGuards)) ?? []
        explorers = (try? container.decodeIfPresent([String: LiveExplorerRun].self, forKey: .explorers)) ?? [:]
        finishProgress = try? container.decodeIfPresent([FinishProgress].self, forKey: .finishProgress)
        hostHealth = try? container.decodeIfPresent(HostHealth.self, forKey: .hostHealth)
    }

    public func agent(_ id: Int64?) -> LiveAgent {
        id.flatMap { agents[$0] } ?? LiveAgent()
    }

    public var activeRunCount: Int { drivingRunIDs.count }
}

extension SetupRecord {
    public static func decoded(from data: Data) -> SetupRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SetupRecord.self, from: data)
    }
}

extension DaemonEnvironment {
    public var loginSummary: String {
        switch report?.provider {
        case .claudeSignIn(let account, let isSignedIn)?:
            isSignedIn ? "Claude signed in\(account.map { " as \($0)" } ?? "")" : "Claude isn’t signed in. Run claude once on this machine and log in."
        case .apiKey(let isStored)?:
            isStored ? "Anthropic API key stored in this machine’s keychain" : "No Anthropic API key on this machine"
        case .notChosen?, nil:
            "Choose how agents sign in, in Settings › Accounts"
        }
    }

    public var isLoginReady: Bool { report?.provider.isOK ?? false }
}

extension KeyedDecodingContainer {
    func decode<Value: Decodable>(_ key: Key, or fallback: Value) throws -> Value {
        try decodeIfPresent(Value.self, forKey: key) ?? fallback
    }
}
