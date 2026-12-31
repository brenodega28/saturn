import Darwin
import Foundation
import Observation

public enum AgentError: Error, LocalizedError, Equatable {
    case nameTaken(String)
    case emptyTask
    case providerNotChosen
    case unknownModel(String)
    case unknownSkills([String])

    public var errorDescription: String? {
        switch self {
        case .nameTaken(let name): "An agent named \(name) already exists in this project."
        case .emptyTask: "Describe a task for the agent."
        case .providerNotChosen: "Choose whether agents use an Anthropic API key or your Claude sign-in before starting one."
        case .unknownModel(let model): "“\(model)” isn’t a known model. Use a Claude alias, a claude- name, or an Antigravity model."
        case .unknownSkills(let skills):
            "\(skills.map { "“\($0)”" }.joined(separator: ", ")) \(skills.count == 1 ? "isn’t an installed skill" : "aren’t installed skills"). Use skills from .claude/skills, ~/.claude/skills or an installed plugin."
        }
    }
}

public enum ProviderError: Error, LocalizedError, Equatable {
    case apiKeyMissing
    case wrongCredentials(expected: ProviderMode, actualSource: String)

    public var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            "Agents are set to use an Anthropic API key, but none is stored in the Keychain. Add one in Settings."
        case .wrongCredentials(let expected, let source):
            "Claude Code started with credentials from “\(source)” instead of your \(expected.title). Saturn stopped the turn so it isn’t billed to the wrong account."
        }
    }
}

public enum AgentLaunchError: Error, LocalizedError, Equatable {
    case missingWorktree(String)
    case missingProject(String)

    public var errorDescription: String? {
        switch self {
        case .missingWorktree(let name): "The worktree for \(name) is missing."
        case .missingProject(let name): "The project folder for \(name) is missing."
        }
    }
}

struct TurnSetup {
    let directory: URL
    var systemPrompt: String
    let readOnly: Bool
    var additionalDirectories: [URL]
    var extraArguments: [String] = []
    var extraAllowedTools: [String] = []
    var hooks: JSONValue?
    var permissions: PermissionPolicy?
    var askTools: [String] = []
    var mcpConfiguration: String?
    var mode: PermissionMode = .standard
    var provider: AgentProvider = .claude
    var agyConfigDirectory: URL?
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

@MainActor
@Observable
public final class AgentRuntime {
    public let database: AppDatabase
    public let paths: AppPaths
    public var claudeExecutable: URL?
    public var agyExecutable: URL?
    public var processEnvironment: [String: String]
    public var providerMode: ProviderMode?
    public var mcpServer: SaturnMCPServer?
    public var handoffTools: @MainActor (Agent) -> Set<HandoffTool> = { _ in [] }
    public var worktreePrepared: (@MainActor (WorktreePreparation) async throws -> Void)?
    public var gitProvider: @MainActor () -> GitClient? = { nil }
    func projectGit(_ project: Project) -> GitClient? {
        project.isRemote ? nil : gitProvider()
    }

    static func refuseSSHProject(_ project: Project?) throws {
        guard let project, project.isRemote else { return }
        throw RemoteProjectUnsupported("Running agents over SSH")
    }
    public var pluginSkills: @MainActor (Project) -> Set<String> = { _ in [] }
    @ObservationIgnored public var planLimitDecision: (@MainActor (Agent) -> PlanLimitDecision)?
    @ObservationIgnored public var planLimitHeldTurn: (@MainActor (AgentSession) -> Void)?
    @ObservationIgnored public var willRemoveWorktree: @MainActor (URL) async -> Void = { _ in }
    public var apiRetryDelays: [Duration] = [.seconds(60), .seconds(300), .seconds(900), .seconds(1800), .seconds(3600)]
    public var autoFailover = true
    public var availableAntigravityModels: [ModelOption]?
    public private(set) var claudeModelVersions: [String: String] = [:]
    @ObservationIgnored public var onClaudeModelVersionsChange: (@MainActor ([String: String]) -> Void)?
    public var isClaudeAccountReady = true
    public var isAntigravityAccountReady = true
    @ObservationIgnored var isProviderCheckPending = false
    public var providerLimitCooldown: Duration = .seconds(900)
    public var chatOwnerContextLimit = ContextRollover.defaultChatOwnerLimit
    public var builderReworkContextLimit = ContextRollover.defaultBuilderReworkLimit
    public private(set) var providerLimits: [AgentProvider: ProviderLimit] = [:]
    @ObservationIgnored private var providerLimitTasks: [AgentProvider: Task<Void, Never>] = [:]
    @ObservationIgnored private var providerLimitStreaks: [AgentProvider: Int] = [:]
    public var crashRestartLimit = 1
    public var lingerGrace: Duration = .seconds(10)
    public var backgroundWorkWaitCap: Duration = .seconds(1800)
    @ObservationIgnored public var waitsOnBackgroundWork: @MainActor (Agent) -> Bool = { _ in false }
    public internal(set) var settingUp: Set<Int64> = []
    public private(set) var usageRevision = 0
    public private(set) var apiCooldownUntil: Date?
    @ObservationIgnored private var apiCooldownProvider: AgentProvider?
    @ObservationIgnored private var cooldownTask: Task<Void, Never>?
    @ObservationIgnored var hookStates: [Int64: AgentHookState] = [:]
    @ObservationIgnored var loweredModes: [Int64: PermissionMode] = [:]

    @ObservationIgnored let secrets: any SecretStore
    @ObservationIgnored public var projectEnvironmentStore: (any ProjectEnvironmentStore)?
    @ObservationIgnored let launcher: any AgentProcessLauncher
    @ObservationIgnored let stopGracePeriod: Duration
    @ObservationIgnored private var sessions: [Int64: AgentSession] = [:]
    @ObservationIgnored private var replyObservers: [@MainActor (Agent, String) -> Void] = []
    @ObservationIgnored private var turnEndObservers: [@MainActor (AgentSession) -> Void] = []
    @ObservationIgnored private var toolCallObservers: [@MainActor (Agent, ToolCall) -> Void] = []
    @ObservationIgnored private var permissionCardObservers: [@MainActor (PermissionRequest, Agent) -> Void] = []
    @ObservationIgnored var turnRouter: (@MainActor (Agent, String, [ChatAttachment], Int64?) -> String?)?
    @ObservationIgnored var relayedPermissionAnswer: (@MainActor (PermissionRequest, PermissionDecision) -> Bool)?
    @ObservationIgnored var onceAnswered: (@MainActor (PermissionRequest, PermissionDecision) -> Void)?
    private var turnQueue: [Int64: [Int64]] = [:]
    @ObservationIgnored public internal(set) var memoryUpdateAgents: Set<Int64> = []
    @ObservationIgnored var reservedPorts: [String: Int] = [:]
    #if DEBUG
    @ObservationIgnored var debugTrace: DebugTrace?
    #endif

    public init(
        database: AppDatabase,
        paths: AppPaths,
        secrets: any SecretStore,
        providerMode: ProviderMode?,
        launcher: any AgentProcessLauncher = ClaudeProcessLauncher(),
        claudeExecutable: URL? = nil,
        agyExecutable: URL? = nil,
        processEnvironment: [String: String] = [:],
        stopGracePeriod: Duration = .seconds(8)
    ) {
        self.database = database
        self.paths = paths
        self.secrets = secrets
        self.providerMode = providerMode
        self.launcher = launcher
        self.claudeExecutable = claudeExecutable
        self.agyExecutable = agyExecutable
        self.processEnvironment = processEnvironment
        self.stopGracePeriod = stopGracePeriod
        #if DEBUG
        self.debugTrace = DebugTrace(paths: paths) { [database] runId in (try? database.run(id: runId))??.title }
        #endif
    }

    public func observeReplies(_ observer: @escaping @MainActor (Agent, String) -> Void) {
        replyObservers.append(observer)
    }

    func turnReplied(_ agent: Agent, _ reply: String) {
        for observer in replyObservers {
            observer(agent, reply)
        }
    }

    public func observeTurnEnds(_ observer: @escaping @MainActor (AgentSession) -> Void) {
        turnEndObservers.append(observer)
    }

    func turnEnded(_ session: AgentSession) {
        for observer in turnEndObservers {
            observer(session)
        }
    }

    func route(_ message: String, images: [ChatAttachment], messageId: Int64?, to agent: Agent) -> String? {
        guard let turnRouter else { return message }
        return turnRouter(agent, message, images, messageId)
    }

    public func observeToolCalls(_ observer: @escaping @MainActor (Agent, ToolCall) -> Void) {
        toolCallObservers.append(observer)
    }

    func toolCalled(_ agent: Agent, _ call: ToolCall) {
        for observer in toolCallObservers {
            observer(agent, call)
        }
    }

    public func observePermissionCards(_ observer: @escaping @MainActor (PermissionRequest, Agent) -> Void) {
        permissionCardObservers.append(observer)
    }

    func permissionCardPosted(_ request: PermissionRequest, by agent: Agent) {
        for observer in permissionCardObservers {
            observer(request, agent)
        }
    }

    public func session(for agent: Agent) -> AgentSession? {
        guard let id = agent.id else { return nil }
        if let session = sessions[id] { return session }
        let session = AgentSession(agent: agent, runtime: self)
        sessions[id] = session
        return session
    }

    var loadedSessions: [AgentSession] { Array(sessions.values) }

    func loadedSession(id: Int64) -> AgentSession? { sessions[id] }

    func evictSession(id: Int64) {
        guard let session = sessions[id], !session.hasProcess, !session.isQueued, !session.isStopping,
              session.queuedTurns.isEmpty, !settingUp.contains(id) else { return }
        session.releaseResources()
        sessions.removeValue(forKey: id)
    }

    public func evictIdleSessions() {
        let archived = sessions.values.filter { session in
            session.agent.archivedAt != nil
                && !session.hasProcess
                && !session.isQueued
                && !session.isStopping
                && session.queuedTurns.isEmpty
                && !settingUp.contains(session.id)
        }
        for session in archived {
            session.releaseResources()
            sessions.removeValue(forKey: session.id)
        }
    }

    public func sessions(inProject projectId: Int64) throws -> [AgentSession] {
        try database.agents(inProject: projectId).compactMap { session(for: $0) }
    }

    @discardableResult
    public func spawn(
        in project: Project,
        name: String,
        model: AgentModel,
        task: String,
        git: GitClient,
        now: Date = .now
    ) async throws -> AgentSession {
        try Self.refuseSSHProject(project)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard providerMode != nil else { throw AgentError.providerNotChosen }
        guard let projectId = project.id else { throw AgentError.emptyTask }
        guard !task.isEmpty else { throw AgentError.emptyTask }
        guard !Slug.make(name).isEmpty else { throw WorktreeError.invalidName(name) }
        let existing = try database.agents(inProject: projectId)
        guard !existing.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame || Slug.make($0.name) == Slug.make(name) }) else {
            throw AgentError.nameTaken(name)
        }

        let manager = WorktreeManager(project: project, git: git)
        let base = try await git.baseBranch(of: project.url)
        let taskSlug = Slug.make(task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "))
        let worktree = try await manager.create(agent: name, slug: taskSlug.isEmpty ? "task" : taskSlug, from: base)

        let agent = try database.insert(Agent(
            projectId: projectId,
            role: AgentKind.builder.rawValue,
            name: name,
            worktreePath: worktree.path.path,
            branch: worktree.branch,
            status: .idle,
            model: model.rawValue,
            task: task,
            baseBranch: base ?? worktree.head,
            port: try nextPort(forProject: projectId),
            createdAt: now,
            updatedAt: now
        ))
        guard let session = session(for: agent) else { throw AgentError.emptyTask }
        startAfterPreparing(session, startTurn: true)
        usageDidChange()
        return session
    }

    public nonisolated static let maxSpawnCount = AgentLimits.ceiling

    public func agentNames(for base: String, count: Int, inProject projectId: Int64) throws -> [String] {
        AgentNaming.names(base: base, count: count, existing: try database.agents(inProject: projectId).map(\.name))
    }

    public func checkSkills(_ skills: [String], in project: Project) throws {
        let unknown = SkillLibrary.unknownSkills(skills, in: project.filesRoot, pluginSkills: pluginSkills(project))
        guard unknown.isEmpty else { throw AgentError.unknownSkills(unknown) }
    }

    @discardableResult
    public func spawn(
        in project: Project,
        kind: AgentKind,
        count: Int,
        git: GitClient,
        pinned: Bool = false,
        name: String? = nil,
        model: String? = nil,
        task: String = "",
        skills: [String] = [],
        spawnedBy spawner: Agent? = nil,
        permissionMode: PermissionMode? = nil,
        now: Date = .now
    ) async throws -> [AgentSession] {
        try Self.refuseSSHProject(project)
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let role = configuredRole(kind, in: project)
        let model = model?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.model
        guard ModelCatalog.isValid(model) else { throw AgentError.unknownModel(model) }
        if ModelCatalog.agentProvider(for: model) == .claude {
            guard providerMode != nil else { throw AgentError.providerNotChosen }
        }
        try checkSkills(skills, in: project)
        let count = min(max(count, 1), Self.maxSpawnCount)
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.name
        guard !Slug.make(base).isEmpty else { throw WorktreeError.invalidName(base) }
        let names = try agentNames(for: base, count: count, inProject: projectId)
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseBranch = try await git.baseBranch(of: project.url)
        let manager = WorktreeManager(project: project, git: git)
        let taskSlug = Slug.make(task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "))

        var spawned: [AgentSession] = []
        for agentName in names {
            var worktreePath: String?
            var branch: String?
            var base = baseBranch
            if role.editsCode {
                let worktree = try await manager.create(agent: agentName, slug: taskSlug.isEmpty ? "task" : taskSlug, from: baseBranch)
                worktreePath = worktree.path.path
                branch = worktree.branch
                base = baseBranch ?? worktree.head
            }
            let agent = try database.insert(Agent(
                projectId: projectId,
                role: role.id,
                name: agentName,
                worktreePath: worktreePath,
                branch: branch,
                status: .idle,
                isPinned: pinned,
                model: model,
                task: task,
                baseBranch: base,
                readOnly: !role.editsCode,
                port: worktreePath == nil ? nil : try nextPort(forProject: projectId),
                spawnedById: spawner?.id,
                skills: skills,
                permissionMode: permissionMode,
                createdAt: now,
                updatedAt: now
            ))
            guard let session = session(for: agent) else { continue }
            spawned.append(session)
        }
        usageDidChange()
        for session in spawned {
            startAfterPreparing(session, startTurn: !task.isEmpty)
        }
        return spawned
    }

    func turnSetup(for agent: Agent) throws -> TurnSetup {
        let project = try database.project(id: agent.projectId)
        try Self.refuseSSHProject(project)
        let repository = project?.url
        let files = project?.filesRoot
        let global = project?.isGlobal == true
        let directory: URL
        if global, let repository {
            directory = repository
        } else if agent.readOnly, let worktree = agent.worktreeURL {
            directory = worktree
        } else if agent.readOnly {
            guard let repository else { throw AgentLaunchError.missingProject(agent.name) }
            directory = repository
        } else {
            guard let worktree = agent.worktreeURL else { throw AgentLaunchError.missingWorktree(agent.name) }
            directory = worktree
        }
        guard FileManager.default.fileExists(atPath: directory.path) else {
            throw agent.readOnly ? AgentLaunchError.missingProject(agent.name) : AgentLaunchError.missingWorktree(agent.name)
        }

        let tools = handoffTools(agent)
        let config = files.map { ProjectConfigLoader.load(repository: $0) }
        let readOnly = launchesReadOnly(agent, global: global, config: config)
        let policy = permissionPolicy(for: agent, global: global, config: config, directory: directory.path)
        let name = AgentNaming.displayName(of: agent, config: config)
        let mode = mcpServer == nil ? .supervised : permissionMode(for: agent, config: config, global: global)
        let shellRules = ClaudeLaunch.shellRules(policy, mode: mode, kind: global ? .general : agent.kind, guarded: mcpServer != nil)
        var prompt = global
            ? General.systemPrompt(agentName: name, home: directory, shellRules: shellRules, role: (config?.preferences ?? ProjectPreferences()).generalRole)
            : agent.ownsChat && !readOnly && agent.worktreeURL == nil
            ? ClaudeLaunch.delegatingSystemPrompt(
                agentName: name, directory: directory, canOpenWorktree: mcpServer != nil && tools.contains(.openWorktree), shellRules: shellRules
            )
            : readOnly
            ? ClaudeLaunch.readOnlySystemPrompt(
                agentName: name, directory: directory, canOpenWorktree: mcpServer != nil && tools.contains(.openWorktree),
                shellRules: shellRules, selfService: ClaudeLaunch.selfService(for: policy)
            )
            : ClaudeLaunch.systemPrompt(agentName: name, worktree: directory, branch: agent.branch, shellRules: shellRules)
        if let guide = ClaudeLaunch.askGuide(policy, mode: mode), mcpServer != nil { prompt += "\n\n" + guide }
        let ownsChat = agent.ownsChat
        if global {
            prompt += "\n\n" + Self.webToolsGuide
            if let files, let memory = memoryPromptSection(for: agent, repository: files) { prompt += "\n\n" + memory }
        } else if let files, let config, let project {
            if let kind = agent.kind {
                let context = RoleContext.build(
                    kind: kind, skills: agent.skills, config: config, repository: files, pluginSkills: pluginSkills(project)
                ).systemPrompt
                if !context.isEmpty { prompt += "\n\n" + context }
            }
            if ownsChat {
                prompt += "\n\n" + Self.skillsGuide(SkillLibrary.skills(in: files, pluginSkills: pluginSkills(project)))
                if let guide = Self.agentProfilesGuide(config) { prompt += "\n\n" + guide }
            }
            if let taskId = agent.taskId {
                let request = try database.task(id: taskId)
                if ownsChat, request?.isMainChat == true {
                    prompt += "\n\n" + AgentKind.commanderPrompt + "\n" + Self.webToolsGuide
                } else {
                    prompt += "\n\n" + Self.chatGuide(tools)
                    if ownsChat, request?.isTask == true { prompt += "\n\n" + AgentKind.pilotPrompt }
                }
                if ownsChat, request?.isOnboarding == true, !global {
                    prompt += "\n\n" + OnboardingDefinition.bundled.instructions
                }
            } else if agent.runId != nil {
                prompt += "\n\n" + Self.webToolsGuide
            }
            if let memory = memoryPromptSection(for: agent, repository: files) { prompt += "\n\n" + memory }
            if !agent.readOnly, let checks = config.checks, let guide = Self.checksGuide(checks) { prompt += "\n\n" + guide }
        }
        if ownsChat, let taskId = agent.taskId, let chat = try database.task(id: taskId) {
            if chat.isMainChat {
                prompt += "\n\n" + PlanGuide.section(for: chat)
            } else if let section = PlanGuide.taskSection(for: chat) {
                prompt += "\n\n" + section
            }
        }
        if mcpServer != nil, agent.taskId == nil, let spawnerID = agent.spawnedById, let spawner = try database.agent(id: spawnerID) {
            prompt += "\n\n" + Self.spawnedAgentGuide(spawner: AgentNaming.displayName(of: spawner, config: config))
        }
        if let port = agent.port {
            prompt += "\n\n" + Self.portGuide(port)
        }

        var additional: [URL] = []
        if agent.readOnly || ownsChat, let runId = agent.runId {
            let resolve: (URL) -> String = { realPath(of: $0) }
            let root = resolve(directory) + "/"
            additional = try database.agents(inProject: agent.projectId)
                .filter { $0.runId == runId && $0.id != agent.id }
                .compactMap(\.worktreeURL)
                .filter { FileManager.default.fileExists(atPath: $0.path) && !(resolve($0) + "/").hasPrefix(root) }
        }
        let provider = ModelCatalog.agentProvider(for: agent.model)
        var setup = TurnSetup(directory: directory, systemPrompt: prompt, readOnly: readOnly, additionalDirectories: additional)
        setup.provider = provider
        setup.permissions = policy
        setup.mode = mode
        if agent.taskId != nil || agent.runId != nil {
            switch policy.level(.network) {
            case _ where !mode.isSupervised: setup.askTools += AgentPermissions.webTools
            case .allow: setup.extraAllowedTools += AgentPermissions.webTools
            case .ask where mcpServer != nil: setup.askTools += AgentPermissions.webTools
            default: break
            }
            setup.extraAllowedTools += AgentPermissions.artifactTools
        }
        if mode.isSupervised, policy.level(.editFiles) == .ask, mcpServer != nil { setup.askTools += AgentPermissions.fileWritingTools }
        let hookChecks = agent.readOnly ? nil : config?.checks
        var mcpEndpoint: MCPEndpoint?
        var hookURL: URL?
        if let server = mcpServer, let agentID = agent.id {
            server.revokeAll(agent: agentID)
            let registered = server.register(agent: agentID, tools: tools)
            mcpEndpoint = registered
            hookURL = server.hookURL(for: registered)
            if !tools.isEmpty {
                if provider == .claude {
                    setup.extraArguments = try registered.launchArguments(configDirectory: paths.agentDirectory(agentID))
                    setup.extraAllowedTools += registered.allowedTools
                }
                setup.systemPrompt += "\n\n" + Self.handoffGuide(tools)
            }
            if let hookURL {
                setup.hooks = Self.hookSettings(checks: hookChecks, policy: policy, mode: mode, url: hookURL)
            }
        }
        if provider == .claude, ownsChat { setup.extraArguments += SaturnSkills.launchArguments(paths: paths) }
        setup = try addingMemoryAccess(to: setup, for: agent, repository: files)
        if provider == .antigravity, let agentID = agent.id {
            setup.agyConfigDirectory = try AntigravityLaunch.prepareConfigDirectory(
                at: paths.agentDirectory(agentID),
                systemPrompt: setup.systemPrompt,
                mcpEndpoint: mcpEndpoint,
                hookURL: hookURL,
                hasChecks: hookChecks?.checks.isEmpty == false,
                hasProtectedPaths: hookChecks?.protectedPaths.isEmpty == false,
                policy: policy,
                mode: mode
            )
        }
        return setup
    }

    func permissionPolicy(for agent: Agent, global: Bool, config: ProjectConfig?, directory: String) -> PermissionPolicy {
        let permissions = config?.permissions ?? PermissionsConfig()
        let readOnly = launchesReadOnly(agent, global: global, config: config)
        return global ? permissions.generalPolicy() : permissions.policy(for: agent.kind, readOnly: readOnly, repository: directory)
    }

    func launchesReadOnly(_ agent: Agent, global: Bool, config: ProjectConfig?) -> Bool {
        guard !global else { return false }
        return (config?.permissions ?? PermissionsConfig()).launchesReadOnly(agent.kind, readOnly: agent.readOnly)
    }

    func permissionMode(for agent: Agent, config: ProjectConfig?, global: Bool = false) -> PermissionMode {
        if let id = agent.id, let lowered = loweredModes[id] { return lowered }
        if let mode = agent.permissionMode { return mode }
        if global { return (config?.preferences ?? ProjectPreferences()).generalRole.permissionMode }
        guard let kind = agent.kind else { return .standard }
        return (config?.role(for: kind) ?? kind.builtInRole).permissionMode
    }

    func launchPermissionMode(for agent: Agent) -> PermissionMode {
        guard mcpServer != nil else { return .supervised }
        let project = (try? database.project(id: agent.projectId)) ?? nil
        let files = project?.filesRoot
        let config = files.map { ProjectConfigLoader.load(repository: $0) }
        return permissionMode(for: agent, config: config, global: project?.isGlobal == true)
    }

    func lowerPermissionMode(of agent: Agent, from mode: PermissionMode) -> PermissionMode? {
        guard let id = agent.id, let lower = mode.fallback else { return nil }
        loweredModes[id] = lower
        return lower
    }

    public func maxConcurrentAgents(inProject projectId: Int64) -> Int {
        let limit = (try? database.project(id: projectId))??.settings.maxConcurrentAgents ?? ProjectSettings().maxConcurrentAgents
        return AgentLimits.clamp(limit)
    }

    public func runningCount(inProject projectId: Int64) -> Int {
        sessions.values.filter { $0.agent.projectId == projectId && $0.isRunning && $0.agent.kind?.keepsLiveSession != true }.count
    }

    public func queuedSessions(inProject projectId: Int64) -> [AgentSession] {
        (turnQueue[projectId] ?? []).compactMap { sessions[$0] }
    }

    public func planLimitDecision(for agent: Agent) -> PlanLimitDecision {
        planLimitDecision?(agent) ?? .allow
    }

    public func isHeldByPlanLimit(_ session: AgentSession) -> Bool {
        planLimitDecision(for: session.agent) == .hold
    }

    public func retryQueuedTurns() {
        for projectId in turnQueue.keys {
            startQueuedTurns(inProject: projectId)
        }
    }

    func shouldQueue(_ session: AgentSession) -> Bool {
        if session.agent.kind?.keepsLiveSession == true { return false }
        let projectId = session.agent.projectId
        let queued = turnQueue[projectId] ?? []
        let provider = ModelCatalog.agentProvider(for: session.agent.model)
        if queued.contains(session.id) || isCoolingDown(for: provider) || isHeldByPlanLimit(session) { return true }
        let waiting = queued.filter { id in sessions[id].map { !isHeldByPlanLimit($0) } ?? true }
        if !session.isRetryingAfterCooldown, isProviderLimited(provider),
           fallbackModel(for: session.agent.model, failingProvider: provider) == nil {
            return true
        }
        return !waiting.isEmpty || runningCount(inProject: projectId) >= maxConcurrentAgents(inProject: projectId)
    }

    public var isCoolingDown: Bool {
        apiCooldownUntil.map { $0 > .now } ?? false
    }

    public func isCoolingDown(for provider: AgentProvider) -> Bool {
        guard isCoolingDown else { return false }
        return apiCooldownProvider == nil || apiCooldownProvider == provider
    }

    public func activeLimit(for provider: AgentProvider, at now: Date = .now) -> ProviderLimit? {
        guard let limit = providerLimits[provider], limit.isActive(at: now) else { return nil }
        return limit
    }

    public func isProviderLimited(_ provider: AgentProvider, at now: Date = .now) -> Bool {
        activeLimit(for: provider, at: now) != nil
    }

    public func isProviderAvailable(_ provider: AgentProvider, at now: Date = .now) -> Bool {
        guard !isProviderCheckPending, !isProviderLimited(provider, at: now) else { return false }
        switch provider {
        case .claude:
            return claudeExecutable != nil && providerMode != nil && isClaudeAccountReady
        case .antigravity:
            return agyExecutable != nil && isAntigravityAccountReady
        }
    }

    public func fallbackModel(
        for currentModel: String,
        failingProvider: AgentProvider,
        at now: Date = .now
    ) -> (provider: AgentProvider, model: String)? {
        guard autoFailover else { return nil }
        let target = failingProvider.other
        guard isProviderAvailable(target, at: now) else { return nil }
        let model = ProviderFailover.fallbackModel(
            from: currentModel,
            to: target,
            availableAntigravityModels: availableAntigravityModels
        )
        return (target, model)
    }

    public func markProviderLimited(
        _ provider: AgentProvider,
        until: Date? = nil,
        reason: String? = nil,
        now: Date = .now
    ) {
        let baseSeconds = providerLimitCooldown / .seconds(1)
        let multiplier: Double
        if until == nil {
            let streak = providerLimitStreaks[provider, default: 0]
            multiplier = min(4.0, pow(2.0, Double(streak)))
            if providerLimits[provider]?.isActive(at: now) != true {
                providerLimitStreaks[provider] = min(streak + 1, 2)
            }
        } else {
            multiplier = 1.0
        }
        let targetUntil = until ?? now.addingTimeInterval(baseSeconds * multiplier)
        guard targetUntil > now else { return }
        if let existing = providerLimits[provider], existing.until >= targetUntil, existing.reason == reason {
            return
        }
        providerLimits[provider] = ProviderLimit(provider: provider, until: targetUntil, reason: reason)
        providerLimitTasks[provider]?.cancel()
        let seconds = max(0.05, targetUntil.timeIntervalSince(now))
        providerLimitTasks[provider] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.providerLimits.removeValue(forKey: provider)
            self.providerLimitTasks.removeValue(forKey: provider)
            for projectId in self.turnQueue.keys {
                self.startQueuedTurns(inProject: projectId)
            }
        }
    }

    public func noteProviderSucceeded(_ provider: AgentProvider) {
        clearProviderLimit(provider)
    }

    public func clearProviderLimit(_ provider: AgentProvider) {
        providerLimitTasks[provider]?.cancel()
        providerLimitTasks.removeValue(forKey: provider)
        providerLimitStreaks[provider] = nil
        guard providerLimits.removeValue(forKey: provider) != nil else { return }
        for projectId in turnQueue.keys {
            startQueuedTurns(inProject: projectId)
        }
    }

    public var activeProviderLimits: [String: Date] {
        let now = Date.now
        var result: [String: Date] = [:]
        for (provider, limit) in providerLimits where limit.isActive(at: now) {
            result[provider.rawValue] = limit.until
        }
        return result
    }

    public var modelProviders: [ModelProvider] {
        ModelCatalog.providers(antigravityModels: availableAntigravityModels, claudeAliasVersions: claudeModelVersions)
    }

    public func restoreClaudeModelVersions(_ versions: [String: String]) {
        claudeModelVersions = versions.filter { AgentModel(rawValue: $0.key) != nil && $0.value.hasPrefix("claude-") }
    }

    func recordClaudeModel(_ reported: String, launchedWith launched: String) {
        guard AgentModel(rawValue: launched) != nil, reported.hasPrefix("claude-"), claudeModelVersions[launched] != reported else { return }
        claudeModelVersions[launched] = reported
        onClaudeModelVersionsChange?(claudeModelVersions)
    }

    func recordProviderFailover(for agent: Agent, from source: AgentProvider, to target: AgentProvider, newModel: String) {
        let title = ModelCatalog.title(for: newModel, in: modelProviders)
        if agent.ownsChat, let taskId = agent.taskId {
            let existingEffort = (try? database.task(id: taskId))??.chatEffort
            try? database.setChatModel(model: newModel, effort: existingEffort, chatId: taskId)
            let summary = ProviderFailover.switchSummary(from: source, to: target, newModelTitle: title)
            _ = try? database.insert(ChatMessage(
                projectId: agent.projectId,
                taskId: taskId,
                kind: .note,
                text: summary,
                runId: agent.runId,
                createdAt: .now
            ))
        }
    }

    func coolDown(for delay: Duration, provider: AgentProvider? = nil) -> Date {
        let until = Date.now.addingTimeInterval(delay / .seconds(1))
        if let current = apiCooldownUntil, current >= until {
            if apiCooldownProvider != provider { apiCooldownProvider = nil }
            return current
        }
        apiCooldownUntil = until
        apiCooldownProvider = provider
        cooldownTask?.cancel()
        cooldownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.apiCooldownUntil = nil
            self.apiCooldownProvider = nil
            self.cooldownTask = nil
            for projectId in self.turnQueue.keys {
                self.startQueuedTurns(inProject: projectId)
            }
        }
        return until
    }

    func enqueue(_ session: AgentSession) {
        let projectId = session.agent.projectId
        if !(turnQueue[projectId] ?? []).contains(session.id) {
            turnQueue[projectId, default: []].append(session.id)
        }
        if isHeldByPlanLimit(session) { planLimitHeldTurn?(session) }
    }

    func dequeue(_ session: AgentSession) {
        turnQueue[session.agent.projectId]?.removeAll { $0 == session.id }
    }

    public func startQueuedTurns(inProject projectId: Int64) {
        let limit = maxConcurrentAgents(inProject: projectId)
        guard let queue = turnQueue[projectId], !queue.isEmpty else { return }
        var remaining: [Int64] = []
        for id in queue {
            guard runningCount(inProject: projectId) < limit, let session = sessions[id] else {
                remaining.append(id)
                continue
            }
            let provider = ModelCatalog.agentProvider(for: session.agent.model)
            if isCoolingDown(for: provider) || isHeldByPlanLimit(session) {
                remaining.append(id)
                continue
            }
            if !session.isRetryingAfterCooldown, isProviderLimited(provider),
               fallbackModel(for: session.agent.model, failingProvider: provider) == nil {
                remaining.append(id)
                continue
            }
            session.startQueuedTurn()
        }
        turnQueue[projectId] = remaining
    }

    public func delete(_ session: AgentSession, in project: Project, git: GitClient, deleteBranch: Bool) async throws {
        try Self.refuseSSHProject(project)
        dequeue(session)
        session.terminateForDeletion()
        let manager = WorktreeManager(project: project, git: git)
        if let path = session.agent.worktreeURL,
           let worktree = try await manager.list().first(where: { $0.agent == path.lastPathComponent }) {
            await willRemoveWorktree(worktree.path)
            try await manager.remove(worktree, force: true, deleteBranch: deleteBranch)
        } else if deleteBranch, let branch = session.agent.branch {
            _ = try? await git.run(["branch", "-D", branch], in: project.url)
        }
        try database.deleteAgent(id: session.id)
        sessions[session.id] = nil
        try? FileManager.default.removeItem(at: paths.agentDirectory(session.id))
        usageDidChange()
        if let projectId = project.id {
            startQueuedTurns(inProject: projectId)
        }
    }

    public func recoverAfterLaunch() throws {
        for agent in try database.agentsWithLiveProcesses() {
            if let pid = agent.processID {
                Self.terminateLeftoverClaude(pid: pid)
            }
            session(for: agent)?.markInterrupted(detail: "Saturn wasn’t running when this turn ended.")
        }
        for agent in try database.agentsQueuedOutsideRuns() {
            session(for: agent)?.markInterrupted(detail: "Saturn quit while this agent was queued.")
        }
    }

    private func endAllProcesses() -> [AgentProcessHandle] {
        sessions.values.compactMap { session in
            session.isRunning ? session.markInterrupted(detail: "Saturn quit during this turn.") : session.endLiveProcess()
        }
    }

    public func terminateAll(gracePeriod: Duration = .seconds(2)) {
        let handles = endAllProcesses()
        let deadline = ContinuousClock.now + gracePeriod
        while handles.contains(where: \.isRunning), ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        for handle in handles where handle.isRunning {
            handle.kill()
        }
    }

    public func terminateAllAsync(gracePeriod: Duration = .seconds(2)) async {
        let handles = endAllProcesses()
        let deadline = ContinuousClock.now + gracePeriod
        while handles.contains(where: \.isRunning), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        for handle in handles where handle.isRunning {
            handle.kill()
        }
    }

    func launchEnvironment() throws -> [String: String] {
        switch providerMode {
        case nil:
            throw AgentError.providerNotChosen
        case .claudeSignIn:
            return ProviderMode.claudeSignIn.environment(base: processEnvironment, apiKey: nil)
        case .apiKey:
            guard let key = try secrets.read(.anthropicAPIKey), !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProviderError.apiKeyMissing
            }
            return ProviderMode.apiKey.environment(base: processEnvironment, apiKey: key)
        }
    }

    func usageDidChange() {
        usageRevision += 1
    }

    static func terminateLeftoverClaude(pid: Int32) {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let lower = path.lowercased()
        guard lower.contains("claude") || lower.contains("agy") || lower.contains("antigravity") else { return }
        kill(pid, SIGTERM)
    }
}
