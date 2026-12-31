import Foundation
import GRDB
import Synchronization

public struct HostOptions: Sendable {
    public var claudeExecutable: URL?
    public var agyExecutable: URL?
    public var launcher: (any AgentProcessLauncher)?
    public var processEnvironment: [String: String]?
    public var changeRetention: Int
    public var listens: Bool
    public var socketPath: URL?
    public var stopGracePeriod: Duration
    public var pollInterval: Duration?
    public var livePublishInterval: Duration
    public var runsBackgroundLoops: Bool
    public var providerMode: ProviderMode?
    public var lavishLauncher: LavishLauncher?
    public var claudeLimits: PlanLimitsPoller.ClaudeFetch?
    public var antigravityLimits: PlanLimitsPoller.AntigravityFetch?
    public var fleetTransport: FleetBridge.Transport?
    public var fleetBackoff: [Duration]?
    public var skipsInitialEnvironmentCheck: Bool
    public var remoteAccessShutdownGrace: Duration
    public var projectEnvironment: (any ProjectEnvironmentStore)?

    public init(
        claudeExecutable: URL? = nil,
        agyExecutable: URL? = nil,
        launcher: (any AgentProcessLauncher)? = nil,
        processEnvironment: [String: String]? = nil,
        changeRetention: Int = ChangeLog.defaultRetention,
        listens: Bool = true,
        socketPath: URL? = nil,
        stopGracePeriod: Duration = .seconds(8),
        pollInterval: Duration? = nil,
        livePublishInterval: Duration = .milliseconds(200),
        runsBackgroundLoops: Bool = true,
        providerMode: ProviderMode? = nil,
        lavishLauncher: LavishLauncher? = nil,
        fleetTransport: FleetBridge.Transport? = nil,
        fleetBackoff: [Duration]? = nil,
        claudeLimits: PlanLimitsPoller.ClaudeFetch? = nil,
        antigravityLimits: PlanLimitsPoller.AntigravityFetch? = nil,
        skipsInitialEnvironmentCheck: Bool = false,
        remoteAccessShutdownGrace: Duration = .seconds(2),
        projectEnvironment: (any ProjectEnvironmentStore)? = nil
    ) {
        self.claudeLimits = claudeLimits
        self.antigravityLimits = antigravityLimits
        self.lavishLauncher = lavishLauncher
        self.fleetTransport = fleetTransport
        self.fleetBackoff = fleetBackoff
        self.claudeExecutable = claudeExecutable
        self.agyExecutable = agyExecutable
        self.launcher = launcher
        self.processEnvironment = processEnvironment
        self.changeRetention = changeRetention
        self.listens = listens
        self.socketPath = socketPath
        self.stopGracePeriod = stopGracePeriod
        self.pollInterval = pollInterval
        self.livePublishInterval = livePublishInterval
        self.runsBackgroundLoops = runsBackgroundLoops
        self.providerMode = providerMode
        self.skipsInitialEnvironmentCheck = skipsInitialEnvironmentCheck
        self.remoteAccessShutdownGrace = remoteAccessShutdownGrace
        self.projectEnvironment = projectEnvironment
    }
}

@MainActor
public final class SaturnHost {
    public let fleetServices = FleetServices()
    public let paths: AppPaths
    public let identity: DaemonIdentity
    public let database: AppDatabase
    public let changeLog: ChangeLog
    public let runtime: AgentRuntime
    public let driver: AgentRunDriver
    public let engine: RunEngine
    public let chatSession: ChatSession
    public let mergeQueue: MergeQueue
    public let idleCleanup: IdleCleanupScheduler
    public let oversight: OversightScheduler
    public let stallReporter: StallReporter
    public let specReviews: SpecReviews
    public let activityFeed: TaskActivityFeed
    public let apps: AppInstanceManager
    public let projectEnvironment: ProjectEnvironment
    public let originFetches = OriginFetchThrottle()
    public private(set) var planLimits: PlanLimitsPoller!
    private var hasPlanLimitReading = false
    public private(set) lazy var planAlerts = PlanLimitAlerts(url: paths.root.appending(path: "plan-alerts.json"))
    public let fleet: FleetBridge
    public private(set) lazy var remoteTasks = RemoteTaskReports(
        fleet: fleet, database: database, origin: identity, relay: chatRelay, chatSession: chatSession
    )
    public private(set) lazy var chatRelay = ChatRelay { [weak self] event in
        guard let server = self?.server, server.clientCount > 0 else { return false }
        server.broadcast(.event(event))
        return true
    }
    public private(set) lazy var explorer: ExplorerService = {
        let service = ExplorerService(runtime: runtime, scratch: paths.root.appending(path: "explorer"))
        service.onChange = { [weak self] in self?.publishLive() }
        return service
    }()
    public let options: HostOptions
    public private(set) var settings: DaemonSettings
    public private(set) var environment = DaemonEnvironment()
    public private(set) var live = LiveState()
    public private(set) var server: DaemonServer?
    public private(set) var launchProblems: [String] = []
    let secrets: any SecretStore
    let locator = ToolLocator()
    let router = CommandRouter()
    var remoteHostInfos: [String: RemoteHostInfo] = [:]
    var pluginSkillCache: [Int64: Set<String>] = [:]
    let pluginSkillRefreshes = PluginSkillRefreshTracker()
    private var lock: InstanceLock?
    private var loops: [Task<Void, Never>] = []
    private var gitExecutable: URL?
    lazy var healthSampler = HostHealthSampler(volume: paths.root, historyStore: HealthHistoryStore(url: paths.healthHistory))
    public private(set) lazy var machine = MachineService(
        probe: SystemMachineProbe(environment: options.processEnvironment ?? locator.environment()), reportURL: paths.machineDiagnostics
    )
    public internal(set) lazy var agentCLIs = makeAgentCLIService()
    public internal(set) var hostHealth: HostHealth?
    private var stopped = false
    private var isAntigravityAuthRunning = false
    private var spendCache: (key: SpendKey, summary: SpendSummary)?
    private let liveInvalidation = LiveInvalidationObserver()
    private var resumableCache = ResumableCache()
    public var onStop: (@MainActor () -> Void)?

    public var git: GitClient? {
        gitExecutable.map { GitClient(executable: $0, runner: runner) }
    }

    var runner: CommandRunner {
        CommandRunner(environment: runtime.processEnvironment)
    }

    public static func start(paths: AppPaths, secrets: any SecretStore) async throws -> SaturnHost {
        try await start(paths: paths, secrets: secrets, options: HostOptions())
    }

    public static func start(paths: AppPaths, secrets: any SecretStore, options: HostOptions) async throws -> SaturnHost {
        let lock = try InstanceLock.acquire(paths: paths)
        let identity = try DaemonFiles.loadIdentity(paths: paths)
        let database = try AppDatabase.open(at: paths.database)
        let host = SaturnHost(paths: paths, identity: identity, database: database, secrets: secrets, options: options, lock: lock)
        do {
            try await host.launch()
        } catch {
            await host.stop()
            throw error
        }
        return host
    }

    private init(paths: AppPaths, identity: DaemonIdentity, database: AppDatabase, secrets: any SecretStore, options: HostOptions, lock: InstanceLock) {
        self.paths = paths
        self.identity = identity
        self.database = database
        self.secrets = secrets
        self.options = options
        self.lock = lock
        self.changeLog = ChangeLog(database: database, retention: options.changeRetention)
        var settings = DaemonFiles.loadSettings(paths: paths) ?? DaemonSettings()
        if let mode = options.providerMode { settings.providerMode = mode }
        self.settings = settings
        let environment = options.processEnvironment ?? ToolLocator().environment()
        self.runtime = AgentRuntime(
            database: database, paths: paths, secrets: secrets, providerMode: settings.providerMode,
            launcher: options.launcher ?? ClaudeProcessLauncher(),
            claudeExecutable: options.claudeExecutable, agyExecutable: options.agyExecutable,
            processEnvironment: environment, stopGracePeriod: options.stopGracePeriod
        )
        self.runtime.autoFailover = settings.isAutoFailoverEnabled
        self.runtime.restoreClaudeModelVersions(settings.claudeModelVersions ?? [:])
        self.driver = AgentRunDriver(runtime: runtime)
        if let pollInterval = options.pollInterval { driver.pollInterval = pollInterval }
        self.engine = RunEngine(database: database, driver: driver)
        self.chatSession = ChatSession(runtime: runtime, engine: engine, driver: driver)
        self.mergeQueue = MergeQueue(driver: driver, engine: engine)
        self.idleCleanup = IdleCleanupScheduler(runtime: runtime)
        self.oversight = OversightScheduler(runtime: runtime)
        self.stallReporter = StallReporter(database: database)
        self.specReviews = SpecReviews(paths: paths, database: database) { throw LavishError.packageMissing }
        self.activityFeed = TaskActivityFeed(database: database, paths: paths)
        self.apps = AppInstanceManager(environment: environment, killGracePeriod: options.stopGracePeriod)
        self.projectEnvironment = ProjectEnvironment(store: options.projectEnvironment ?? KeychainProjectEnvironmentStore(), database: database)
        self.fleet = FleetBridge(
            database: database, clientID: identity.id, replicasDirectory: paths.root.appending(path: "fleet", directoryHint: .isDirectory),
            transport: options.fleetTransport
        )
        fleet.backoff = options.fleetBackoff
        database.writer.add(transactionObserver: liveInvalidation, extent: .observerLifetime)
    }

    private func wire() {
        driver.gitProvider = { [weak self] in self?.git }
        runtime.gitProvider = { [weak self] in self?.git }
        idleCleanup.gitProvider = { [weak self] in self?.git }
        oversight.driver = driver
        runtime.pluginSkills = { [weak self] project in
            project.id.flatMap { self?.pluginSkillCache[$0] } ?? []
        }
        runtime.worktreePrepared = { [weak runtime] preparation in
            try await runtime?.runSetupScript(preparation)
        }
        let removing: @MainActor (URL) async -> Void = { [weak self] worktree in
            self?.server?.broadcast(.event(.worktreeRemoving(path: worktree.path)))
        }
        driver.willRemoveWorktree = removing
        runtime.willRemoveWorktree = removing
        idleCleanup.willRemoveWorktree = removing
        runtime.observeTurnEnds { [weak self] session in
            guard session.agent.ownsChat, session.agent.status == .idle, let taskId = session.agent.taskId,
                  !session.isRunning, !session.isQueued else { return }
            self?.server?.broadcast(.event(.chatTurnEnded(taskId: taskId)))
        }
        let updater = PinnedMemoryUpdater(runtime: runtime)
        driver.memoryUpdater = updater
        updater.observe(engine)
        mergeQueue.wakeCommander = { [weak chatSession] chat, prompt in chatSession?.wakeCommander(chat, with: prompt) }
        mergeQueue.onChange = { [weak self] in self?.publishLive() }
        runtime.onClaudeModelVersionsChange = { [weak self] versions in self?.saveClaudeModelVersions(versions) }
        driver.onFinishProgress = { [weak self] in self?.publishLive() }
        wirePlanLimits()
        wireSpecReviews()
        wireProjectTools()
        wireChatRelay()
        wireFleet()
        wireProjectMachines()
        wireApps()
        wireEnv()
        machine.onProgress = { [weak self] report in self?.server?.broadcast(.event(.machineDiagnostics(report))) }
        registerCommands()
    }

    private func launch() async throws {
        wire()
        applyFastEnvironment(locateExecutables: !options.skipsInitialEnvironmentCheck)
        runtime.isProviderCheckPending = !options.skipsInitialEnvironmentCheck
        do {
            try runtime.recoverAfterLaunch()
        } catch {
            launchProblems.append("Couldn’t recover agents: \(error.localizedDescription)")
        }
        try await driver.ensureServer()
        do {
            try engine.recover()
            engine.releaseExpiredPlanLimitHolds()
        } catch {
            launchProblems.append("Couldn’t recover runs: \(error.localizedDescription)")
        }
        for problem in launchProblems {
            FileHandle.standardError.write(Data("saturnd: \(problem)\n".utf8))
        }
        do {
            try mergeQueue.recover()
            refreshMergeQueueIfNeeded()
        } catch {
            launchProblems.append("Couldn’t recover the merge queue: \(error.localizedDescription)")
        }
        engine.startOrphanWatchdog()
        publishLive()
        if options.listens {
            server = try DaemonServer(host: self, socket: options.socketPath ?? paths.daemonSocket)
            server?.remoteAccess.relayFleet { [weak self] daemonID in self?.fleet.relayTarget(daemonID: daemonID) }
        }
        loops.append(Task { [weak self] in
            guard let self else { return }
            if !self.options.skipsInitialEnvironmentCheck {
                _ = await self.checkEnvironment()
            }
            await self.chatSession.startReadyTasks()
        })
        if options.runsBackgroundLoops {
            startLoops()
        }
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.options.livePublishInterval else { return }
                try? await Task.sleep(for: interval)
                self?.tickLive()
            }
        })
        fleet.start()
    }

    private func startLoops() {
        idleCleanup.start()
        oversight.start()
        planLimits.start()
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.sampleHostHealth()
                try? await Task.sleep(for: HostHealthSampler.interval)
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.publishActivity()
            }
        })
        loops.append(Task { [weak self] in
            await self?.specReviews.resume()
        })
        loops.append(Task { [weak self] in
            await self?.deleteAgentsOfClosedRequests()
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                for project in (try? self.database.openProjects()) ?? [] {
                    FailureLog.attempt("post the weekly summary for \(project.name)") { try WeeklySummary.postIfDue(for: project, database: self.database) }
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.reportStalledWorkers()
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.syncRemoteTasks()
            }
        })
        loops.append(Task { [weak self] in
            var lastRevision = -1
            while !Task.isCancelled {
                guard let self else { return }
                if self.runtime.usageRevision != lastRevision {
                    lastRevision = self.runtime.usageRevision
                    self.postChatSpendWarnings()
                }
                try? await Task.sleep(for: .seconds(2))
            }
        })
    }

    public func stop() async {
        guard await shutDown() else { return }
        lock?.release()
        lock = nil
        onStop?()
    }

    func resetAllData() async {
        guard await shutDown() else { return }
        FailureLog.attempt("close the database") { try (database.writer as? DatabasePool)?.close() }
        let socket = options.socketPath ?? paths.daemonSocket
        let lockFile = InstanceLock.lockFile(in: paths)
        FailureLog.attempt("clear Saturn’s data") {
            try DataReset.perform(paths: paths, secrets: secrets, keeping: [socket, paths.daemonSocket, lockFile])
        }
        try? FileManager.default.removeItem(at: socket)
        try? FileManager.default.removeItem(at: lockFile)
        lock?.release()
        lock = nil
        onStop?()
    }

    private func shutDown() async -> Bool {
        guard !stopped else { return false }
        stopped = true
        server?.broadcast(.event(.shuttingDown))
        server?.stop()
        server = nil
        loops.forEach { $0.cancel() }
        loops = []
        planLimits.stop()
        idleCleanup.stop()
        oversight.stop()
        specReviews.stopListening()
        engine.stopOrphanWatchdog()
        fleet.stop()
        await apps.stopAll()
        await runtime.terminateAllAsync(gracePeriod: options.stopGracePeriod)
        changeLog.waitUntilFlushed()
        return true
    }

    public var isStopped: Bool { stopped }

    func deleteAgentsOfClosedRequests() async {
        for project in (try? database.liveProjects()) ?? [] {
            guard let git = git(for: project) else { continue }
            await chatSession.deleteAgentsOfClosedRequests(in: project, git: git)
        }
    }

    func git(for project: Project) -> GitClient? {
        guard let destination = project.host else { return git }
        return GitClient(ssh: SSHClient(destination: destination, runner: runner))
    }

    func reportStalledWorkers(now: Date = .now) {
        let activeWorkers = runtime.loadedSessions.filter { $0.isWatchedForStalls && $0.isRunning && $0.lastOutputAt != nil }
        var stalled: [StalledWorker] = []
        if !activeWorkers.isEmpty {
            let openProjectIDs = Set(((try? database.openProjects()) ?? []).compactMap(\.id))
            for session in activeWorkers where openProjectIDs.contains(session.agent.projectId) {
                guard let last = session.lastOutputAt else { continue }
                stalled.append(StalledWorker(agent: session.agent, lastOutputAt: last, workerOutputAt: session.lastWorkerOutputAt, stallMinutes: WorkerState.defaultStallMinutes))
            }
        }
        FailureLog.attempt("report stalled workers") {
            try stallReporter.report(stalled, now: now, pilot: { [runtime] worker in
                guard let pilot = runtime.pilotToNudge(about: worker, now: now) else { return nil }
                return { message in pilot.send(message) }
            })
        }
    }

    func postChatSpendWarnings() {
        FailureLog.attempt("record chat spend warnings") { try database.recordChatSpendWarnings() }
    }

    func updateSettings(_ change: (inout DaemonSettings) -> Void) throws {
        change(&settings)
        try DaemonFiles.saveSettings(settings, paths: paths)
        runtime.providerMode = settings.providerMode
        runtime.autoFailover = settings.isAutoFailoverEnabled
        environment.autoFailover = settings.isAutoFailoverEnabled
        environment.planLimitThreshold = settings.effectivePlanLimitThreshold
        planLimits.threshold = settings.effectivePlanLimitThreshold
        if planLimits.limits != nil { updatePlanLimitGuards(planLimits.guards) }
    }

    func saveClaudeModelVersions(_ versions: [String: String]) {
        FailureLog.attempt("save observed Claude model versions") {
            try updateSettings { $0.claudeModelVersions = versions.isEmpty ? nil : versions }
        }
        publishLive()
    }

    private func applyFastEnvironment(locateExecutables: Bool = false) {
        let baseEnvironment = options.processEnvironment ?? locator.environment()
        let checkLocator = options.processEnvironment.map { ToolLocator(environment: $0) } ?? locator
        gitExecutable = checkLocator.locate("git")
        let claudePath = options.claudeExecutable ?? (locateExecutables ? checkLocator.locate("claude") : nil)
        let agyPath = options.agyExecutable ?? (locateExecutables ? checkLocator.locate("agy") : nil)
        if locateExecutables {
            if options.claudeExecutable == nil { runtime.claudeExecutable = claudePath }
            if options.agyExecutable == nil { runtime.agyExecutable = agyPath }
        }
        runtime.isClaudeAccountReady = claudePath != nil || settings.providerMode != nil
        runtime.isAntigravityAccountReady = agyPath != nil
        runtime.processEnvironment = baseEnvironment
        var environment = DaemonEnvironment(
            gitPath: gitExecutable?.path,
            claudePath: claudePath?.path,
            agyPath: agyPath?.path,
            providerMode: settings.providerMode,
            providerReady: runtime.isClaudeAccountReady,
            autoFailover: settings.isAutoFailoverEnabled
        )
        environment.planLimitThreshold = settings.effectivePlanLimitThreshold
        environment.dataDirectory = paths.root.path
        environment.processEnvironment = ["PATH": baseEnvironment["PATH"] ?? "", "HOME": baseEnvironment["HOME"] ?? NSHomeDirectory()]
        self.environment = environment
    }

    @discardableResult
    public func checkEnvironment() async -> DaemonEnvironment {
        let baseEnvironment = options.processEnvironment ?? locator.environment()
        let checkLocator = options.processEnvironment.map { ToolLocator(environment: $0) } ?? locator
        let report = await EnvironmentChecker(
            locator: checkLocator, runner: CommandRunner(environment: baseEnvironment), secrets: secrets, mode: settings.providerMode
        ).check()
        gitExecutable = report.git.path
        if options.claudeExecutable == nil {
            runtime.claudeExecutable = report.claude.isOK ? report.claude.path : nil
        }
        if options.agyExecutable == nil {
            runtime.agyExecutable = (report.agy?.isOK ?? false) ? report.agy?.path : nil
        }
        runtime.availableAntigravityModels = report.agyModels
        runtime.isClaudeAccountReady = options.claudeExecutable != nil || report.isClaudeReady
        runtime.isAntigravityAccountReady = options.agyExecutable != nil || report.isAntigravityReady
        runtime.processEnvironment = baseEnvironment
        var environment = DaemonEnvironment(
            gitPath: report.git.path?.path,
            claudePath: (options.claudeExecutable ?? report.claude.path)?.path,
            claudeProblem: Self.problem(report.claude, tool: "Claude Code"),
            gitProblem: Self.problem(report.git, tool: "git"),
            agyPath: (options.agyExecutable ?? report.agy?.path)?.path,
            agyProblem: report.agy.flatMap { Self.problem($0, tool: "Antigravity") } ?? report.agyProblem,
            agyModels: report.agyModels,
            agyAccount: report.agyStatus?.account,
            agyReady: report.isAntigravityReady,
            providerMode: settings.providerMode,
            providerReady: report.provider.isOK,
            providerProblem: Self.describe(report.provider),
            autoFailover: settings.isAutoFailoverEnabled
        )
        environment.planLimitThreshold = settings.effectivePlanLimitThreshold
        if options.claudeExecutable != nil { environment.claudeProblem = nil }
        if options.agyExecutable != nil { environment.agyProblem = nil }
        environment.fileVaultOn = await Self.fileVaultStatus()
        environment.report = report
        environment.dataDirectory = paths.root.path
        environment.processEnvironment = ["PATH": baseEnvironment["PATH"] ?? "", "HOME": baseEnvironment["HOME"] ?? NSHomeDirectory()]
        self.environment = environment
        finishProviderCheck()
        publishLive()
        return environment
    }

    private func finishProviderCheck() {
        guard runtime.isProviderCheckPending else { return }
        runtime.isProviderCheckPending = false
        engine.updatePlanLimitGuards(engine.planLimitGuards)
    }

    static func fileVaultStatus() async -> Bool? {
        let url = URL(fileURLWithPath: "/usr/bin/fdesetup")
        guard FileManager.default.isExecutableFile(atPath: url.path),
              let result = try? await CommandRunner().run(url, ["status"]) else { return nil }
        return result.standardOutput.contains("FileVault is On")
    }

    static func problem(_ check: ToolCheck, tool: String) -> String? {
        switch check {
        case .found: nil
        case .missing: "\(tool) isn’t installed on this machine."
        case .broken(_, let message): "\(tool) is installed but didn’t run: \(message)"
        }
    }

    static func describe(_ status: ProviderStatus) -> String? {
        switch status {
        case .notChosen: "Choose how agents sign in to Claude."
        case .apiKey(let isStored): isStored ? nil : "No Anthropic API key is stored on this machine."
        case .claudeSignIn(let account, let isSignedIn): isSignedIn ? account.map { "Signed in as \($0)" } : "Claude Code isn’t signed in on this machine. Run claude once and log in."
        }
    }

    func sampleHostHealth() {
        hostHealth = healthSampler.sample()
        publishLive()
    }

    func tickLive() {
        refreshMergeQueueIfNeeded()
        publishLive()
    }

    private func refreshMergeQueueIfNeeded() {
        guard liveInvalidation.takeMergeQueueDirty() else { return }
        if !mergeQueue.refresh() { liveInvalidation.markMergeQueueDirty() }
    }

    private func refreshResumableCacheIfNeeded() {
        guard liveInvalidation.takeAgentsDirty() else { return }
        let snapshot: (Set<Int64>, [(id: Int64, isFailed: Bool)])? = try? database.writer.read { db in
            let liveIDs = try Int64.fetchAll(db, sql: """
                SELECT id FROM project
                WHERE (isOpen = 1 AND kind != ?) OR kind = ?
                """, arguments: [ProjectKind.eval.rawValue, ProjectKind.global.rawValue])
            let rows = try Row.fetchAll(db, sql: """
                SELECT agent.id, agent.status
                FROM agent
                JOIN project ON project.id = agent.projectId
                WHERE agent.archivedAt IS NULL
                  AND ((project.isOpen = 1 AND project.kind != ?) OR project.kind = ?)
                  AND agent.status IN (?, ?, ?, ?)
                """, arguments: [
                    ProjectKind.eval.rawValue,
                    ProjectKind.global.rawValue,
                    AgentStatus.paused.rawValue,
                    AgentStatus.interrupted.rawValue,
                    AgentStatus.stopped.rawValue,
                    AgentStatus.failed.rawValue,
                ])
            let resumable = rows.compactMap { row -> (Int64, Bool)? in
                guard let id: Int64 = row["id"], let status: String = row["status"] else { return nil }
                return (id, status == AgentStatus.failed.rawValue)
            }
            return (Set(liveIDs), resumable)
        }
        guard let (liveIDs, resumable) = snapshot else {
            liveInvalidation.markAgentsDirty()
            return
        }
        var map: [Int64: Bool] = [:]
        map.reserveCapacity(resumable.count)
        for (id, isFailed) in resumable {
            var setupFailed = false
            if isFailed, let record = SetupRecord.load(from: paths.agentDirectory(id)) {
                setupFailed = record.status != .succeeded && record.status != .running
            }
            map[id] = setupFailed
        }
        resumableCache = ResumableCache(liveProjectIDs: liveIDs, unloadedResumable: map)
    }

    static func quantizedOutputDate(_ date: Date?) -> Date? {
        guard let date else { return nil }
        let bucket = floor(date.timeIntervalSinceReferenceDate / 2.0) * 2.0
        return Date(timeIntervalSinceReferenceDate: bucket)
    }

    func publishLive() {
        refreshResumableCacheIfNeeded()
        var state = LiveState()
        state.hostHealth = hostHealth
        state.startedAt = live.startedAt
        state.environment = environment
        state.usageRevision = runtime.usageRevision
        state.apiCooldownUntil = runtime.apiCooldownUntil
        let limits = runtime.activeProviderLimits
        state.providerLimits = limits.isEmpty ? nil : limits
        state.claudeModelVersions = runtime.claudeModelVersions.isEmpty ? nil : runtime.claudeModelVersions
        state.waitingForCapacity = engine.waitingForCapacity
        state.drivingRunIDs = Set(engine.runs.keys.filter { engine.isDriving(runID: $0) })
        state.mcpReady = runtime.mcpServer != nil
        state.mergeQueue = mergeQueue.entries.isEmpty ? nil : mergeQueue.entries
        state.finishProgress = driver.publishedFinishProgress(activeRunIDs: Set(engine.runs.keys))
        state.spend = currentSpend()
        state.planLimits = planLimits.limits
        state.planAlerts = planAlerts.alerts
        state.planLimitGuards = engine.planLimitGuards
        state.explorers = explorer.liveRuns
        let updating = driver.memoryUpdater?.updatingAgentIDs ?? []
        let liveProjectIDs = resumableCache.liveProjectIDs

        var loadedIDs: Set<Int64> = []
        for session in runtime.loadedSessions where liveProjectIDs.contains(session.agent.projectId) {
            loadedIDs.insert(session.id)
            var agent = LiveAgent()
            agent.isRunning = session.isRunning
            agent.isStopping = session.isStopping
            agent.isQueued = session.isQueued
            agent.canResume = session.canResume
            agent.isSettingUp = runtime.isSettingUp(session)
            agent.setupFailed = runtime.setupFailed(session)
            agent.isUpdatingMemory = updating.contains(session.id)
            agent.queuedMessages = session.queuedMessages
            agent.queuedMessageIds = session.queuedMessageIds
            agent.lastOutputAt = Self.quantizedOutputDate(session.lastOutputAt)
            agent.retryingAt = session.retryingAt
            agent.apiRetry = session.apiRetry.map(LiveRetry.init)
            agent.backgroundJobs = session.backgroundJobs
            guard agent != LiveAgent() else { continue }
            state.agents[session.id] = agent
        }

        for (agentID, setupFailed) in resumableCache.unloadedResumable where !loadedIDs.contains(agentID) {
            var agent = LiveAgent()
            agent.canResume = true
            agent.setupFailed = setupFailed
            agent.isSettingUp = runtime.settingUp.contains(agentID)
            agent.isUpdatingMemory = updating.contains(agentID)
            state.agents[agentID] = agent
        }

        guard state != live else { return }
        live = state
        server?.broadcast(.live(state))
    }

    func wirePlanLimits() {
        planLimits = PlanLimitsPoller(
            claude: options.claudeLimits ?? { try await PlanLimits.Claude.fetch() },
            antigravity: options.antigravityLimits ?? { [weak self] in
                guard let self else { return .notInstalledLimits }
                return try await AntigravityUsage.fetch(agy: antigravityExecutable(), environment: runtime.processEnvironment)
            }
        )
        planLimits.threshold = settings.effectivePlanLimitThreshold
        planLimits.onChange = { [weak self] limits in
            guard let self else { return }
            planAlerts.record(limits)
            publishLive()
        }
        planLimits.onGuardsChange = { [weak self] guards in self?.updatePlanLimitGuards(guards) }
        wirePlanLimitGuard()
    }

    func wirePlanLimitGuard() {
        runtime.planLimitDecision = { [weak engine] agent in engine?.planLimitDecision(for: agent) ?? .allow }
        runtime.planLimitHeldTurn = { [weak engine] _ in
            Task { @MainActor in engine?.evaluatePlanLimitHolds() }
        }
        runtime.observeTurnEnds { [weak engine] session in
            guard session.agent.runId != nil || session.agent.kind == .pilot else { return }
            Task { @MainActor in engine?.evaluatePlanLimitHolds() }
        }
        engine.planLimitFailover = { [weak self] provider in
            guard let self, runtime.autoFailover, runtime.isProviderAvailable(provider.other) else { return false }
            return !engine.planLimitGuards.contains { $0.provider == provider.other }
        }
        engine.runTurns = { [weak self] runId in
            guard let self, let run = engine.runs[runId] else { return RunTurns() }
            var sessions = (try? runtime.runSessions(runId: runId, projectId: run.projectId)) ?? []
            if let pilot = try? database.chatOwner(taskId: run.taskId), let session = runtime.session(for: pilot) { sessions.append(session) }
            return RunTurns(
                running: sessions.filter(\.isRunning).count,
                heldQueued: sessions.filter { $0.isQueued && runtime.isHeldByPlanLimit($0) }.count
            )
        }
        engine.planLimitReleased = { [weak runtime] in runtime?.retryQueuedTurns() }
    }

    func updatePlanLimitGuards(_ guards: [PlanLimitGuard]) {
        let applicable = settings.providerMode == .apiKey ? guards.filter { $0.provider != .claude } : guards
        guard applicable != engine.planLimitGuards || !hasPlanLimitReading else { return }
        hasPlanLimitReading = true
        engine.updatePlanLimitGuards(applicable)
        server?.broadcast(.event(.planLimitChanged(guards: applicable)))
        publishLive()
    }

    func antigravityExecutable() -> URL? {
        if let agy = options.agyExecutable ?? environment.agyPath.map({ URL(fileURLWithPath: $0) }) { return agy }
        return ToolLocator(environment: runtime.processEnvironment).locate("agy")
    }

    public func signInAntigravity(timeout: Duration = .seconds(180)) async throws -> DaemonEnvironment {
        try await runAntigravityAuthCommand(
            arguments: ["login"],
            action: "sign-in",
            timeout: timeout,
            timeoutMessage: "Antigravity sign-in timed out. Try again and complete sign-in in your browser."
        )
    }

    public func signOutAntigravity(timeout: Duration = .seconds(15)) async throws -> DaemonEnvironment {
        try await runAntigravityAuthCommand(
            arguments: ["logout"],
            action: "sign-out",
            timeout: timeout,
            timeoutMessage: "Antigravity sign-out timed out."
        )
    }

    private func runAntigravityAuthCommand(
        arguments: [String],
        action: String,
        timeout: Duration,
        timeoutMessage: String
    ) async throws -> DaemonEnvironment {
        guard !isAntigravityAuthRunning else {
            throw CommandFailure(code: .failed, message: "An Antigravity sign-in or sign-out is already in progress.")
        }
        guard let agy = antigravityExecutable() else {
            throw CommandFailure(code: .failed, message: "Antigravity isn’t installed on this machine. Install the `agy` CLI first.")
        }
        guard FileManager.default.isExecutableFile(atPath: agy.path) else {
            throw CommandFailure(code: .failed, message: "Antigravity at \(agy.path) isn’t executable.")
        }

        isAntigravityAuthRunning = true
        defer { isAntigravityAuthRunning = false }

        let env = runtime.processEnvironment
        let outcome = try await Self.runProcessWithTimeout(
            executable: agy,
            arguments: arguments,
            environment: env,
            timeout: timeout
        )
        if outcome.timedOut {
            throw CommandFailure(code: .failed, message: timeoutMessage)
        }
        guard outcome.result.succeeded else {
            let detail = (outcome.result.standardError + "\n" + outcome.result.standardOutput).trimmed
            let message = detail.isEmpty
                ? "Antigravity \(action) failed (exit code \(outcome.result.exitCode))."
                : detail
            throw CommandFailure(code: .failed, message: message)
        }

        let updated = await checkEnvironment()
        Task { @MainActor [weak self] in
            _ = await self?.planLimits.refreshNow()
        }
        return updated
    }

    private nonisolated static func runProcessWithTimeout(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        timeout: Duration
    ) async throws -> (result: CommandResult, timedOut: Bool) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        let termination = AsyncStream<Int32> { continuation in
            process.terminationHandler = { finished in
                continuation.yield(finished.terminationStatus)
                continuation.finish()
            }
        }

        do {
            try process.run()
        } catch {
            throw CommandFailure(code: .failed, message: "Couldn’t run Antigravity: \(error.localizedDescription)")
        }

        let timedOut = Mutex(false)
        let timer = Task {
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            timedOut.withLock { $0 = true }
            if process.isRunning {
                process.terminate()
            }
        }

        async let output = readPipeToEnd(outputPipe.fileHandleForReading)
        async let error = readPipeToEnd(errorPipe.fileHandleForReading)

        var exitCode: Int32 = -1
        for await status in termination {
            exitCode = status
        }
        timer.cancel()

        let result = CommandResult(
            exitCode: exitCode,
            standardOutput: String(decoding: await output, as: UTF8.self),
            standardError: String(decoding: await error, as: UTF8.self)
        )
        return (result, timedOut.withLock { $0 })
    }

    private nonisolated static func readPipeToEnd(_ handle: FileHandle) async -> Data {
        await withCheckedContinuation { continuation in
            let state = Mutex<(data: Data, continuation: CheckedContinuation<Data, Never>?)>((Data(), continuation))
            handle.readabilityHandler = { fh in
                let chunk = fh.availableData
                if chunk.isEmpty {
                    fh.readabilityHandler = nil
                    let finished = state.withLock { box -> (Data, CheckedContinuation<Data, Never>?) in
                        let cont = box.continuation
                        box.continuation = nil
                        return (box.data, cont)
                    }
                    finished.1?.resume(returning: finished.0)
                } else {
                    state.withLock { $0.data.append(chunk) }
                }
            }
        }
    }

    func currentSpend(at date: Date = .now, calendar: Calendar = .current) -> SpendSummary? {
        let key = SpendKey(
            revision: runtime.usageRevision,
            week: UsagePeriod.week.start(at: date, calendar: calendar),
            month: UsagePeriod.month.start(at: date, calendar: calendar)
        )
        if let spendCache, spendCache.key == key { return spendCache.summary }
        guard let summary = try? database.spendSummary(at: date, calendar: calendar) else { return spendCache?.summary }
        spendCache = (key, summary)
        return summary
    }

    func publishActivity(working: Set<Int64>? = nil) {
        let working = working ?? Set(live.agents.filter(\.value.isRunning).map(\.key))
        for change in activityFeed.changes(working: working) {
            server?.broadcast(.event(.taskActivity(taskId: change.taskId, lines: change.lines)))
        }
    }

    public func status() -> DaemonStatus {
        DaemonStatus(
            identity: identity, buildVersion: SaturnProtocol.buildVersion, pid: getpid(), dataDirectory: paths.root.path,
            activeRuns: live.activeRunCount, runningAgents: live.agents.values.filter(\.isRunning).count,
            clients: server?.clientCount ?? 0, environment: environment, startedAt: live.startedAt
        )
    }
}

struct SpendKey: Equatable {
    var revision: Int
    var week: Date?
    var month: Date?
}

private struct ResumableCache {
    var liveProjectIDs: Set<Int64> = []
    var unloadedResumable: [Int64: Bool] = [:]
}

private final class LiveInvalidationObserver: TransactionObserver, @unchecked Sendable {
    private static let liveAgentTables: Set<String> = ["agent", "project"]
    private static let mergeQueueTables: Set<String> = ["mergeQueue", "run", "task", "project"]

    private let flags = Mutex<(agentsDirty: Bool, mergeQueueDirty: Bool)>((true, true))
    private var pendingAgents = false
    private var pendingMergeQueue = false

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        Self.liveAgentTables.contains(eventKind.tableName) || Self.mergeQueueTables.contains(eventKind.tableName)
    }

    func databaseDidChange(with event: DatabaseEvent) {
        if Self.liveAgentTables.contains(event.tableName) { pendingAgents = true }
        if Self.mergeQueueTables.contains(event.tableName) { pendingMergeQueue = true }
    }

    func databaseDidCommit(_ db: Database) {
        let agents = pendingAgents
        let mergeQueue = pendingMergeQueue
        pendingAgents = false
        pendingMergeQueue = false
        guard agents || mergeQueue else { return }
        flags.withLock {
            if agents { $0.agentsDirty = true }
            if mergeQueue { $0.mergeQueueDirty = true }
        }
    }

    func databaseDidRollback(_ db: Database) {
        pendingAgents = false
        pendingMergeQueue = false
    }

    func takeAgentsDirty() -> Bool {
        flags.withLock {
            let value = $0.agentsDirty
            $0.agentsDirty = false
            return value
        }
    }

    func markAgentsDirty() {
        flags.withLock { $0.agentsDirty = true }
    }

    func markMergeQueueDirty() {
        flags.withLock { $0.mergeQueueDirty = true }
    }

    func takeMergeQueueDirty() -> Bool {
        flags.withLock {
            let value = $0.mergeQueueDirty
            $0.mergeQueueDirty = false
            return value
        }
    }
}
