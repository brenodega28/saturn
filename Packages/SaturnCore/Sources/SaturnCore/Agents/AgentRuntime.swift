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
    @ObservationIgnored public var willRemoveWorktree: @MainActor (URL) async -> Void = { _ in }
    public var apiRetryDelays: [Duration] = [.seconds(60), .seconds(300), .seconds(900), .seconds(1800), .seconds(3600)]
    public var autoFailover = true
    public var availableAntigravityModels: [ModelOption]?
    public var isClaudeAccountReady = true
    public var isAntigravityAccountReady = true
    public var providerLimitCooldown: Duration = .seconds(900)
    public var chatOwnerContextLimit = ContextRollover.defaultChatOwnerLimit
    public var builderReworkContextLimit = ContextRollover.defaultBuilderReworkLimit
    public private(set) var providerLimits: [AgentProvider: ProviderLimit] = [:]
    @ObservationIgnored private var providerLimitTasks: [AgentProvider: Task<Void, Never>] = [:]
    @ObservationIgnored private var providerLimitStreaks: [AgentProvider: Int] = [:]
    public var crashRestartLimit = 1
    public var lingerGrace: Duration = .seconds(10)
    public internal(set) var settingUp: Set<Int64> = []
    public private(set) var usageRevision = 0
    public private(set) var apiCooldownUntil: Date?
    @ObservationIgnored private var apiCooldownProvider: AgentProvider?
    @ObservationIgnored private var cooldownTask: Task<Void, Never>?
    @ObservationIgnored var hookStates: [Int64: AgentHookState] = [:]
    @ObservationIgnored var loweredModes: [Int64: PermissionMode] = [:]

    @ObservationIgnored let secrets: any SecretStore
    @ObservationIgnored let launcher: any AgentProcessLauncher
    @ObservationIgnored let stopGracePeriod: Duration
    @ObservationIgnored private var sessions: [Int64: AgentSession] = [:]
    @ObservationIgnored private var replyObservers: [@MainActor (Agent, String) -> Void] = []
    @ObservationIgnored private var turnEndObservers: [@MainActor (AgentSession) -> Void] = []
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

    public func session(for agent: Agent) -> AgentSession? {
        guard let id = agent.id else { return nil }
        if let session = sessions[id] { return session }
        let session = AgentSession(agent: agent, runtime: self)
        sessions[id] = session
        return session
    }

    public func sessions(inProject projectId: Int64) throws -> [AgentSession] {
        try database.agents(inProject: projectId).compactMap { session(for: $0) }
    }

    public var hasRunningAgents: Bool {
        sessions.values.contains { $0.isRunning }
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
        let policy = permissionPolicy(for: agent, global: global, config: config, directory: directory.path)
        let name = AgentNaming.displayName(of: agent, config: config)
        let mode = mcpServer == nil ? .supervised : permissionMode(for: agent, config: config, global: global)
        let shellRules = ClaudeLaunch.shellRules(policy, mode: mode, guarded: mcpServer != nil)
        var prompt = global
            ? General.systemPrompt(agentName: name, home: directory, shellRules: shellRules, role: (config?.preferences ?? ProjectPreferences()).generalRole)
            : agent.readOnly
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
                    prompt += "\n\n" + Self.chatGuide(workflows: config.workflows, defaultWorkflow: config.preferences.defaultWorkflow)
                    if ownsChat, request?.isTask == true { prompt += "\n\n" + AgentKind.pilotPrompt }
                }
                if ownsChat, request?.isOnboarding == true {
                    prompt += "\n\n" + OnboardingDefinition.bundled.instructions
                }
            } else if agent.runId != nil {
                prompt += "\n\n" + Self.webToolsGuide
            }
            if let memory = memoryPromptSection(for: agent, repository: files) { prompt += "\n\n" + memory }
            if !agent.readOnly, let checks = config.checks, let guide = Self.checksGuide(checks) { prompt += "\n\n" + guide }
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
        var setup = TurnSetup(directory: directory, systemPrompt: prompt, readOnly: agent.readOnly, additionalDirectories: additional)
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
        return global ? permissions.generalPolicy() : permissions.policy(for: agent.kind, readOnly: agent.readOnly, repository: directory)
    }

    func permissionMode(for agent: Agent, config: ProjectConfig?, global: Bool = false) -> PermissionMode {
        if let id = agent.id, let lowered = loweredModes[id] { return lowered }
        if let mode = agent.permissionMode { return mode }
        if global { return (config?.preferences ?? ProjectPreferences()).generalRole.permissionMode }
        guard let kind = agent.kind else { return .standard }
        return (config?.role(for: kind) ?? kind.builtInRole).permissionMode
    }

    func lowerPermissionMode(of agent: Agent, from mode: PermissionMode) -> PermissionMode? {
        guard let id = agent.id, let lower = mode.fallback else { return nil }
        loweredModes[id] = lower
        return lower
    }

    static func handoffGuide(_ tools: Set<HandoffTool>) -> String {
        let lines = HandoffTool.allCases.filter(tools.contains).map { "- `\($0.qualifiedName)`: \($0.description)" }
        return "Saturn gives you these tools to hand back your work and coordinate with other agents:\n" + lines.joined(separator: "\n")
    }

    static var webToolsGuide: String {
        "You can use \(codeList(AgentPermissions.webTools)) to look things up on the web. "
            + "To open a claude.ai artifact link the user shares, call `Artifact` with `action: \"read\"` and the link as `url`; "
            + "never fetch artifact links with `WebFetch`, because their pages are drawn by JavaScript and come back empty. "
            + "Use \(codeList(AgentPermissions.artifactDataTools)) for an artifact's data and comments."
    }

    static func codeList(_ names: [String]) -> String {
        let quoted = names.map { "`\($0)`" }
        guard let last = quoted.last, quoted.count > 1 else { return quoted.joined() }
        return quoted.dropLast().joined(separator: ", ") + " and " + last
    }

    static func chatGuide(workflows: [WorkflowDefinition], defaultWorkflow: String? = nil) -> String {
        let list = workflows.map { workflow in
            let marker = workflow.id == defaultWorkflow ? " (the default: propose it unless another fits clearly better)" : ""
            return "- `\(workflow.id)`: \(workflow.displayName)\(marker)\(workflow.description.isEmpty ? "" : " — \(workflow.description)")"
        }
        return """
        # Chatting with the user
        You own one chat in Saturn. The user talks to you in a chat; each of their messages arrives as your next turn, and your final text in a turn is shown to them as your reply. Keep replies short and direct.
        Answer questions by reading the code. \(webToolsGuide) When work should be done, propose a run with `\(HandoffTool.proposeRun.qualifiedName)`. The user starts it; then you plan it as the run's Pilot, with everything you discussed. Only change code yourself when it can't wait for a run, after opening your own worktree with `\(HandoffTool.openWorktree.qualifiedName)`.
        When you draft a spec with `\(HandoffTool.draftSpec.qualifiedName)`, it carries every approval the run needs up front: name its `workflow` and list every worker the run will use, each with its role, reason, skills, model and model_reason. The page shows the user the workflow, the workers and the total agent count, and its Approve & start button approves the spec and starts the run. That approval is the user's go-ahead: as the run's Pilot, plan within the approved workers and don't ask again for approval of the plan, the workflow or the number of agents. Approving it also approves each worker's model. Saturn rejects a plan with more builders, a role the spec doesn't list or a model it didn't approve; ask the user before going beyond the spec. \(HandoffTool.specCardRule)
        When the user types `\(SaturnSkills.rateRepoCommand)`, Saturn runs its bundled `\(SaturnSkills.qualifiedRateRepo)` skill: follow it to rate this repo for agent readiness and finish by calling `\(HandoffTool.postRepoRating.qualifiedName)`. To rate the repo on your own, invoke that skill with the Skill tool. It never writes files.
        While a run is going, the user's messages come with its status. Answer from that status, and use `\(HandoffTool.messageAgent.qualifiedName)` to pass instructions on to the run's agents.
        During a run, questions the run's agents ask with `\(HandoffTool.askHuman.qualifiedName)` come to you, not the user, batched in one message from Saturn. Answer what you can from the code, the conversation and the brief, and fix environment problems yourself where your tools allow (for example `\(HandoffTool.openWorktree.qualifiedName)` and allowed commands), replying to each agent with `\(HandoffTool.messageAgent.qualifiedName)`. Bring everything you can't resolve to the user as ONE merged `\(HandoffTool.askHuman.qualifiedName)` that names the agents each point affects, and once they answer, pass the answers back to each agent with `\(HandoffTool.messageAgent.qualifiedName)`.
        When a run step fails, times out, loops too often or can't merge, Saturn sends it to you before the user. Fix it with your tools, then call `\(HandoffTool.resolveRunHold.qualifiedName)`; if you can't, ask the user with `\(HandoffTool.askHuman.qualifiedName)`.
        Workflows you can propose:
        \(list.isEmpty ? "(none; tell the user to add one in Settings › Workflows)" : list.joined(separator: "\n"))
        """
    }

    static func skillsGuide(_ skills: [InstalledSkill]) -> String {
        guard !skills.isEmpty else {
            return "# Skills for your agents\nNo skills are installed yet, so builders and checkers start with their own knowledge only."
        }
        let list = skills.map { "- `\($0.name)` (\($0.source.title.lowercased()))\($0.description.isEmpty ? "" : ": \($0.description)")" }
        return """
        # Skills for your agents
        Each builder and checker loads only the skills you choose for it, in a plan task's `skills` or in `\(HandoffTool.spawnAgent.qualifiedName)`. Pick the ones that match the work; skip skills that don't apply. Installed skills:
        \(list.joined(separator: "\n"))
        """
    }

    static func agentProfilesGuide(_ config: ProjectConfig) -> String? {
        let profiles = config.agents
        guard !profiles.isEmpty else { return nil }
        let list = profiles.map { "- `\($0.id)` (\($0.kind.rawValue))\($0.description.isEmpty ? "" : ": \($0.description)")" }
        var guide = """
        # Agent profiles
        This project defines these agent profiles. Start one with `profile` in `\(HandoffTool.spawnAgent.qualifiedName)`, or name its id in a workflow step's `agent:`:
        \(list.joined(separator: "\n"))
        """
        if let note = replacedKindsNote(config.replacedKinds) { guide += "\n" + note }
        return guide
    }

    private static func replacedKindsNote(_ replaced: Set<AgentKind>) -> String? {
        let names = AgentKind.spawnable.filter(replaced.contains).map(\.rawValue)
        guard !names.isEmpty else { return nil }
        let kinds = names.joined(separator: " and ")
        let plain = names.joined(separator: " or ")
        return "These profiles replace the plain \(kinds): always pass `profile` to \(HandoffTool.spawnAgent.qualifiedName); a plain \(plain) is refused."
    }

    static func spawnedAgentGuide(spawner: String) -> String {
        """
        # Reporting back
        \(spawner) started you. When you end a turn, Saturn sends \(spawner) your report: the summary you pass to `\(HandoffTool.submitResult.qualifiedName)`, or else your final reply. Questions you ask with `\(HandoffTool.askHuman.qualifiedName)` go to \(spawner), `\(HandoffTool.messageAgent.qualifiedName)` reaches only \(spawner), and \(spawner)'s messages arrive as your next message.
        """
    }

    public func maxConcurrentAgents(inProject projectId: Int64) -> Int {
        let limit = (try? database.project(id: projectId))??.settings.maxConcurrentAgents ?? ProjectSettings().maxConcurrentAgents
        return AgentLimits.clamp(limit)
    }

    public func runningCount(inProject projectId: Int64) -> Int {
        sessions.values.filter { $0.agent.projectId == projectId && $0.isRunning }.count
    }

    public func queuedSessions(inProject projectId: Int64) -> [AgentSession] {
        (turnQueue[projectId] ?? []).compactMap { sessions[$0] }
    }

    func shouldQueue(_ session: AgentSession) -> Bool {
        let projectId = session.agent.projectId
        let waiting = turnQueue[projectId] ?? []
        let provider = ModelCatalog.agentProvider(for: session.agent.model)
        if waiting.contains(session.id) || isCoolingDown(for: provider) { return true }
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
        guard !isProviderLimited(provider, at: now) else { return false }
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
        providerLimitStreaks[provider] = nil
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

    func recordProviderFailover(for agent: Agent, from source: AgentProvider, to target: AgentProvider, newModel: String) {
        let title = ModelCatalog.title(for: newModel, in: ModelCatalog.providers(antigravityModels: availableAntigravityModels))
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
    }

    func dequeue(_ session: AgentSession) {
        turnQueue[session.agent.projectId]?.removeAll { $0 == session.id }
    }

    public func startQueuedTurns(inProject projectId: Int64) {
        let limit = maxConcurrentAgents(inProject: projectId)
        guard let queue = turnQueue[projectId], !queue.isEmpty else { return }
        var remaining: [Int64] = []
        var started = 0
        for id in queue {
            guard runningCount(inProject: projectId) + started < limit, let session = sessions[id] else {
                remaining.append(id)
                continue
            }
            let provider = ModelCatalog.agentProvider(for: session.agent.model)
            if isCoolingDown(for: provider) {
                remaining.append(id)
                continue
            }
            if !session.isRetryingAfterCooldown, isProviderLimited(provider),
               fallbackModel(for: session.agent.model, failingProvider: provider) == nil {
                remaining.append(id)
                continue
            }
            started += 1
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

    public func terminateAll(gracePeriod: Duration = .seconds(2)) {
        let handles = sessions.values
            .filter(\.isRunning)
            .compactMap { $0.markInterrupted(detail: "Saturn quit during this turn.") }
        let deadline = ContinuousClock.now + gracePeriod
        while handles.contains(where: \.isRunning), ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        for handle in handles where handle.isRunning {
            handle.kill()
        }
    }

    public func terminateAllAsync(gracePeriod: Duration = .seconds(2)) async {
        let handles = sessions.values
            .filter(\.isRunning)
            .compactMap { $0.markInterrupted(detail: "Saturn quit during this turn.") }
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

extension AgentRuntime {
    public func createRunAgent(
        in project: Project,
        kind: AgentKind,
        model: String? = nil,
        skills: [String] = [],
        name: String? = nil,
        runId: Int64,
        runStepId: Int64?,
        planTaskId: String? = nil,
        task: String,
        readOnlyWorktree: (path: URL, branch: String?)? = nil,
        permissionMode: PermissionMode? = nil,
        git: GitClient,
        now: Date = .now
    ) async throws -> AgentSession {
        try Self.refuseSSHProject(project)
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let role = configuredRole(kind, in: project)
        let model = model?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.model
        guard ModelCatalog.isValid(model) else { throw AgentError.unknownModel(model) }
        if ModelCatalog.agentProvider(for: model) == .claude {
            guard providerMode != nil else { throw AgentError.providerNotChosen }
        }
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.name
        guard let agentName = try agentNames(for: base, count: 1, inProject: projectId).first else {
            throw WorktreeError.invalidName(base)
        }
        let baseBranch = try await git.baseBranch(of: project.url)
        var worktreePath: String?
        var branch: String?
        var resolvedBase = baseBranch
        var port: Int?
        if let readOnlyWorktree {
            worktreePath = readOnlyWorktree.path.path
            branch = readOnlyWorktree.branch
            port = try reservedPorts.removeValue(forKey: realPath(of: readOnlyWorktree.path)) ?? nextPort(forProject: projectId)
        } else if role.editsCode {
            let taskSlug = Slug.make(task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "))
            let worktree = try await WorktreeManager(project: project, git: git)
                .create(agent: agentName, slug: taskSlug.isEmpty ? "task" : taskSlug, from: baseBranch)
            worktreePath = worktree.path.path
            branch = worktree.branch
            resolvedBase = baseBranch ?? worktree.head
            port = try nextPort(forProject: projectId)
        }
        let agent = try database.insert(Agent(
            projectId: projectId,
            runId: runId,
            role: role.id,
            name: agentName,
            worktreePath: worktreePath,
            branch: branch,
            status: .idle,
            model: model,
            task: task,
            baseBranch: resolvedBase,
            runStepId: runStepId,
            readOnly: !role.editsCode,
            planTaskId: planTaskId,
            port: port,
            skills: skills,
            permissionMode: permissionMode,
            createdAt: now,
            updatedAt: now
        ))
        guard let session = session(for: agent) else { throw AgentError.emptyTask }
        usageDidChange()
        if let readOnlyWorktree {
            adoptIntegrationSetupLog(from: readOnlyWorktree.path, into: session)
        } else if worktreePath != nil {
            try await prepareWorktree(of: session)
        }
        return session
    }

    public func openWorktree(for session: AgentSession, in project: Project, git: GitClient) async throws {
        try Self.refuseSSHProject(project)
        let agent = session.agent
        let baseBranch = try await git.baseBranch(of: project.url)
        let taskSlug = Slug.make((agent.task.nilIfEmpty ?? "chat").split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "))
        let worktree = try await WorktreeManager(project: project, git: git)
            .create(agent: agent.name, slug: taskSlug.isEmpty ? "chat" : taskSlug, from: baseBranch)
        session.adoptWorktree(worktree, baseBranch: baseBranch, port: try nextPort(forProject: agent.projectId))
        usageDidChange()
        try await prepareWorktree(of: session)
    }

    func chatOwnerKind(in project: Project, taskId: Int64) throws -> AgentKind {
        AgentKind.owner(of: try database.task(id: taskId), global: project.isGlobal)
    }

    func configuredRole(_ kind: AgentKind, in project: Project) -> RoleDefinition {
        ProjectPreferences.load(repository: project.filesRoot).role(for: kind)
    }

    public func createChatOwner(in project: Project, taskId: Int64, model: String? = nil, now: Date = .now) throws -> AgentSession {
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let kind = try chatOwnerKind(in: project, taskId: taskId)
        let role = configuredRole(kind, in: project)
        let resolvedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? role.model
        guard ModelCatalog.isValid(resolvedModel) else { throw AgentError.unknownModel(resolvedModel) }
        if ModelCatalog.agentProvider(for: resolvedModel) == .claude {
            guard providerMode != nil else { throw AgentError.providerNotChosen }
        }
        guard let name = try agentNames(for: role.name, count: 1, inProject: projectId).first else {
            throw WorktreeError.invalidName(role.name)
        }
        let agent = try database.insert(Agent(
            projectId: projectId, role: kind.rawValue, name: name, status: .idle, model: resolvedModel,
            readOnly: !project.isGlobal, taskId: taskId, createdAt: now, updatedAt: now
        ))
        guard let session = session(for: agent) else { throw AgentError.emptyTask }
        usageDidChange()
        return session
    }

    public func pauseAll(inProject projectId: Int64) throws -> Int {
        var paused = 0
        for session in try sessions(inProject: projectId) where session.isRunning || session.isQueued {
            session.pause()
            paused += 1
        }
        return paused
    }

    public func pinnedAgentToReuse(kind: AgentKind, inProject projectId: Int64, excluding: Set<Int64>, activeRunIDs: Set<Int64>) throws -> AgentSession? {
        try database.agents(inProject: projectId)
            .filter { agent in
                guard let id = agent.id, agent.isPinned, agent.kind == kind, !agent.readOnly, agent.archivedAt == nil, agent.taskId == nil,
                      !excluding.contains(id), !(agent.runId.map(activeRunIDs.contains) ?? false) else { return false }
                return [.idle, .stopped, .interrupted].contains(agent.status)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .lazy.compactMap { self.session(for: $0) }
            .first { !$0.isRunning && !$0.isQueued }
    }

    public func reassign(
        _ session: AgentSession, toRun runId: Int64, runStepId: Int64?, planTaskId: String, task: String, skills: [String] = [], in project: Project, git: GitClient
    ) async throws {
        try Self.refuseSSHProject(project)
        let agent = session.agent
        let manager = WorktreeManager(project: project, git: git)
        let base = try await git.baseBranch(of: project.url) ?? "HEAD"
        let slug = Slug.make(task.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")).nilIfEmpty ?? "task"
        var branch = try manager.branchName(agent: agent.name, slug: slug)
        if try await git.hasCommit("refs/heads/\(branch)", in: project.url) { branch += "-run-\(runId)" }
        let worktree: URL
        if let existing = agent.worktreeURL, (try? await project.fileSystem.fileExists(existing)) == true {
            let status = try await git.run(["status", "--porcelain"], in: existing)
            guard status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkflowDriverError.notReady("\(agent.name) has uncommitted changes in its worktree, so it can’t take a new task.")
            }
            try await git.run(["switch", "-c", branch, base], in: existing)
            worktree = existing
        } else {
            let created = try await manager.create(agent: agent.name, slug: slug + (branch.hasSuffix("-run-\(runId)") ? "-run-\(runId)" : ""), from: base)
            worktree = created.path
            branch = created.branch ?? branch
        }
        session.reassign(runId: runId, runStepId: runStepId, planTaskId: planTaskId, task: task, skills: skills, worktree: worktree, branch: branch, baseBranch: base)
        usageDidChange()
        try await prepareWorktree(of: session)
    }

    public func runSessions(runId: Int64, projectId: Int64) throws -> [AgentSession] {
        try database.agents(inProject: projectId).filter { $0.runId == runId }.compactMap { session(for: $0) }
    }
}

