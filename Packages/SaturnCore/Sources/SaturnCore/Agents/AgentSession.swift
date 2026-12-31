import Foundation
import Observation

@MainActor
@Observable
public final class AgentSession: Identifiable {
    public static let continuePrompt = "Continue where you left off."
    public static let handBackPrompt = """
        I made changes in your worktree while you were paused. Check `git status` and `git diff` before continuing, \
        then carry on with the task.
        """

    public nonisolated let id: Int64
    public private(set) var agent: Agent
    @ObservationIgnored private var _transcript: Transcript?
    @ObservationIgnored private var _lastContextTokens: Int?
    private var transcriptVersion = 0
    public private(set) var queuedTurns: [AgentTurn] = []
    public private(set) var waitingTurn: AgentTurn?
    public private(set) var apiRetry: APIRetry?
    public private(set) var lastOutputAt: Date?
    @ObservationIgnored public private(set) var lastWorkerOutputAt: Date?
    public private(set) var completedTurns = 0
    @ObservationIgnored var holdsQueuedTurns = false
    @ObservationIgnored private var deferredTurn: AgentTurn?
    @ObservationIgnored private var currentTurn: AgentTurn?
    @ObservationIgnored private var apiErrorInProcess: ClaudeAPIError?
    @ObservationIgnored private var sessionStartedInProcess = false
    @ObservationIgnored private var apiFailures = 0
    @ObservationIgnored private var failedProvidersInTurn: Set<AgentProvider> = []
    @ObservationIgnored private var crashRestarts = 0
    @ObservationIgnored private var isRestoringWorktree = false

    @ObservationIgnored private unowned let runtime: AgentRuntime
    @ObservationIgnored private let log: TranscriptLog
    private var handle: AgentProcessHandle? {
        didSet { if handle !== oldValue { jobTracker.removeAll() } }
    }
    private var jobTracker = BackgroundJobs()
    @ObservationIgnored private var backgroundWait: BackgroundWait?
    private var stopTarget: AgentStatus?
    @ObservationIgnored private var restartAfterStop = false
    @ObservationIgnored private var pendingFailure: String?
    @ObservationIgnored private var launchedMode: ProviderMode?
    @ObservationIgnored private var launchedProvider: AgentProvider = .claude
    @ObservationIgnored private var launchedPermissionMode: PermissionMode?
    @ObservationIgnored private var launchedFreshSession = false
    @ObservationIgnored private var permissionModeRefusal: String?
    @ObservationIgnored private var turnCompletedInProcess = false
    @ObservationIgnored private var launchedLive = false
    @ObservationIgnored private var launchedModel: String?
    @ObservationIgnored private var retiring = false
    private var awaitingResult = false
    @ObservationIgnored private var latestReply: String?
    @ObservationIgnored private var specCardRule = SpecCardReplyRule()

    init(agent: Agent, runtime: AgentRuntime) {
        self.id = agent.id ?? -1
        self.agent = agent
        self.runtime = runtime
        self.log = TranscriptLog(url: runtime.paths.transcript(agent.id ?? -1))
    }

    public var transcript: Transcript {
        _ = transcriptVersion
        return ensureTranscriptLoaded()
    }

    public var lastContextTokens: Int {
        _ = transcriptVersion
        if let tokens = _lastContextTokens { return tokens }
        let loaded = ensureTranscriptLoaded()
        _lastContextTokens = loaded.lastContextTokens
        return loaded.lastContextTokens
    }

    var isTranscriptLoaded: Bool { _transcript != nil }

    var canEvictWhenIdle: Bool {
        handle == nil && !isQueued && !isStopping && queuedTurns.isEmpty && deferredTurn == nil
            && !holdsQueuedTurns && !isWaitingOnBackgroundWork && !isRestoringWorktree && apiFailures == 0
    }

    func releaseResources() {
        log.close()
        _transcript = nil
    }

    private func ensureTranscriptLoaded() -> Transcript {
        if let loaded = _transcript { return loaded }
        let loaded = Transcript(lines: log.readLines())
        _transcript = loaded
        if _lastContextTokens == nil {
            _lastContextTokens = loaded.lastContextTokens
        }
        return loaded
    }

    private func applyTranscript(_ event: ClaudeEvent) {
        var current = ensureTranscriptLoaded()
        current.apply(event)
        _transcript = current
        transcriptVersion &+= 1
    }

    private func setLastContextTokens(_ tokens: Int) {
        _lastContextTokens = tokens
        transcriptVersion &+= 1
    }

    public var queuedMessages: [String] { queuedTurns.map(\.text) }

    public var backgroundJobs: [LiveBackgroundJob] { jobTracker.jobs }

    public var queuedMessageIds: [Int64] { queuedTurns.compactMap(\.messageId) }

    public var isRunning: Bool { handle != nil && !isLiveIdle }

    var hasProcess: Bool { handle != nil }

    var isWaitingOnBackgroundWork: Bool { backgroundWait != nil }

    var isLiveIdle: Bool { handle != nil && launchedLive && !awaitingResult && !retiring && stopTarget == nil }

    private var acceptsLiveInput: Bool { handle != nil && launchedLive && !retiring && stopTarget == nil }

    private var liveProcessIsStale: Bool {
        agent.model != launchedModel
            || runtime.providerMode != launchedMode
            || runtime.launchPermissionMode(for: agent) != launchedPermissionMode
            || shouldRollOverContext
            || runtime.isProviderLimited(launchedProvider)
            || runtime.planLimitDecision(for: agent) == .failover
    }

    public var isStopping: Bool { stopTarget != nil }

    public var isQueued: Bool { waitingTurn != nil }

    var isRetryingAfterCooldown: Bool { apiFailures > 0 }

    var shouldResetForRework: Bool {
        guard agent.sessionId != nil else { return false }
        let limit = runtime.builderReworkContextLimit
        return limit == 0 || lastContextTokens >= limit
    }

    public var retryingAt: Date? {
        guard isQueued else { return nil }
        let provider = ModelCatalog.agentProvider(for: agent.model)
        let cooldown = runtime.isCoolingDown(for: provider) ? runtime.apiCooldownUntil : nil
        let limit = (!isRetryingAfterCooldown && runtime.fallbackModel(for: agent.model, failingProvider: provider) == nil)
            ? runtime.activeLimit(for: provider)?.until : nil
        switch (cooldown, limit) {
        case (let a?, let b?): return max(a, b)
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return nil
        }
    }

    public var canResume: Bool {
        handle == nil && !isQueued && agent.archivedAt == nil && [.paused, .interrupted, .stopped, .failed].contains(agent.status)
    }

    public func setPinned(_ pinned: Bool) {
        guard agent.isPinned != pinned else { return }
        agent.isPinned = pinned
        persist()
    }

    public func togglePin() {
        setPinned(!agent.isPinned)
    }

    public func attach(toRun runId: Int64) {
        guard agent.runId != runId else { return }
        agent.runId = runId
        agent.runStepId = nil
        persist()
    }

    func reassign(runId: Int64, runStepId: Int64?, planTaskId: String, task: String, skills: [String], worktree: URL, branch: String, baseBranch: String?) {
        agent.runId = runId
        agent.runStepId = runStepId
        agent.planTaskId = planTaskId
        agent.task = task
        agent.skills = skills
        agent.worktreePath = worktree.path
        agent.branch = branch
        agent.baseBranch = baseBranch
        agent.status = .idle
        agent.sessionId = nil
        persist()
    }

    func adoptWorktree(_ worktree: Worktree, baseBranch: String?, port: Int?) {
        agent.worktreePath = worktree.path.path
        agent.branch = worktree.branch
        agent.baseBranch = baseBranch ?? worktree.head
        agent.port = port
        agent.readOnly = false
        persist()
    }

    func releaseWorktree() {
        agent.worktreePath = nil
        agent.branch = nil
        agent.baseBranch = nil
        agent.port = nil
        agent.readOnly = true
        persist()
    }

    func startNewSession() {
        endLiveProcess()
        guard handle == nil, !isQueued, agent.sessionId != nil else { return }
        agent.sessionId = nil
        setLastContextTokens(0)
        persist()
    }

    func clearSession() {
        endLiveProcess()
        guard handle == nil else { return }
        leaveQueue()
        holdsQueuedTurns = false
        queuedTurns.removeAll()
        deferredTurn = nil
        currentTurn = nil
        agent.sessionId = nil
        agent.status = .idle
        setLastContextTokens(0)
        apiFailures = 0
        crashRestarts = 0
        record(notice: .cleared)
        log.close()
        persist()
    }

    public func send(_ message: String, images: [ChatAttachment] = [], messageId: Int64? = nil) {
        guard let message = runtime.route(message, images: images, messageId: messageId, to: agent) else { return }
        let turn = AgentTurn(message.trimmingCharacters(in: .whitespacesAndNewlines), images: images.filter(\.isImage), messageId: messageId)
        guard !turn.text.isEmpty || !turn.images.isEmpty else { return }
        if !holdsQueuedTurns, tryWriteLiveMessage(turn) { return }
        if handle != nil || isQueued || isRestoringWorktree || holdsQueuedTurns {
            queuedTurns.append(turn)
        } else {
            beginTurn(with: turn)
        }
    }

    func dropQueuedTurn(matching message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = queuedTurns.firstIndex(where: { $0.text == trimmed && $0.images.isEmpty && $0.messageId == nil }) else { return }
        queuedTurns.remove(at: index)
    }

    func releaseQueuedTurns() {
        holdsQueuedTurns = false
        guard !isQueued, !isRestoringWorktree else { return }
        if handle != nil, !isLiveIdle { return }
        guard let next = takeQueuedTurns() else { return }
        if !tryWriteLiveMessage(next) { beginTurn(with: next) }
    }

    public func pause() {
        requestStop(.paused)
    }

    public func setModel(_ model: String) {
        guard agent.model != model else { return }
        if ModelCatalog.agentProvider(for: agent.model) != ModelCatalog.agentProvider(for: model) {
            agent.sessionId = nil
        }
        agent.model = model
        persist()
        endLiveProcess()
    }

    public func stop() {
        holdsQueuedTurns = false
        queuedTurns.removeAll()
        requestStop(.stopped)
    }

    public func takeOver() {
        requestStop(.takenOver)
    }

    public func resume() {
        guard handle == nil, !isQueued, !isRestoringWorktree else { return }
        let turn = deferredTurn ?? AgentTurn(transcript.session == nil && !agent.task.isEmpty ? agent.task : Self.continuePrompt)
        record(notice: .resumed)
        beginTurn(with: turn)
    }

    public func handBack() {
        guard handle == nil, agent.status == .takenOver else { return }
        record(notice: .handedBack)
        beginTurn(with: AgentTurn(Self.handBackPrompt))
    }

    public func restart() {
        leaveQueue()
        endLiveProcess()
        if handle != nil {
            restartAfterStop = true
            queuedTurns.removeAll()
            requestStop(.stopped)
        } else {
            performRestart()
        }
    }

    func start() {
        guard !agent.task.isEmpty else { return }
        record(notice: .started)
        beginTurn(with: AgentTurn(agent.task))
    }

    func startQueuedTurn() {
        guard let turn = waitingTurn else { return }
        waitingTurn = nil
        #if DEBUG
        runtime.debugTrace?.lifecycle("dequeued", agent: agent)
        #endif
        launchTurn(with: turn)
    }

    @discardableResult
    func markInterrupted(detail: String) -> AgentProcessHandle? {
        leaveQueue()
        let interrupted = handle
        interrupted?.terminate()
        handle = nil
        stopTarget = nil
        agent.status = .interrupted
        agent.processID = nil
        record(notice: .interrupted, detail: detail)
        log.close()
        persist()
        return interrupted
    }

    func terminateForDeletion() {
        leaveQueue()
        stopTarget = .stopped
        handle?.terminate()
        handle = nil
        log.close()
    }

    func failSetup(_ message: String) {
        fail(message)
    }

    func clearSetupFailure() {
        guard handle == nil, agent.status == .failed else { return }
        agent.status = .idle
        agent.lastError = nil
        persist()
    }

    func archive(detail: String, at date: Date) {
        endLiveProcess()
        guard handle == nil else { return }
        leaveQueue()
        agent.status = .stopped
        agent.archivedAt = date
        record(notice: .stopped, detail: detail)
        releaseResources()
        persist()
        runtime.evictSession(id: id)
    }

    @discardableResult
    func endLiveProcess() -> AgentProcessHandle? {
        guard isLiveIdle, let live = handle else { return nil }
        handle = nil
        agent.processID = nil
        live.terminate()
        log.close()
        persist()
        return live
    }

    private func tryWriteLiveMessage(_ turn: AgentTurn) -> Bool {
        guard acceptsLiveInput, !isQueued, !isRestoringWorktree else { return false }
        if awaitingResult || !liveProcessIsStale {
            writeLiveMessage(turn)
            return true
        }
        endLiveProcess()
        return false
    }

    private func writeLiveMessage(_ turn: AgentTurn) {
        guard let handle else { return }
        do {
            try handle.send(line: ClaudeEvent.userLine(turn.text, images: turn.images))
        } catch {
            awaitingResult = false
            endLiveProcess()
            return beginTurn(with: turn)
        }
        if !turn.isReplay {
            record(line: ClaudeEvent.userLine(turn.text, images: turn.images, includingImageData: false))
        }
        guard !awaitingResult else { return }
        currentTurn = turn
        beginSelfStartedTurn()
    }

    private func beginSelfStartedTurn() {
        awaitingResult = true
        latestReply = nil
        specCardRule.reset()
        agent.status = .working
        agent.lastError = nil
        lastOutputAt = .now
        persist()
    }

    private func handleLiveTurnCompleted(_ source: AgentProcessHandle) {
        guard stopTarget == nil, pendingFailure == nil, apiErrorInProcess == nil else {
            retiring = true
            source.kill()
            return
        }
        awaitingResult = false
        markTurnSucceeded()
        if let next = takeQueuedTurns() { return writeLiveMessage(next) }
        if liveProcessIsStale { endLiveProcess() }
        runtime.turnEnded(self)
    }

    private func markTurnSucceeded() {
        apiFailures = 0
        failedProvidersInTurn.removeAll()
        crashRestarts = 0
        completedTurns += 1
        runtime.noteProviderSucceeded(launchedProvider)
        agent.status = .idle
        log.close()
        persist()
    }

    private func takeQueuedTurns() -> AgentTurn? {
        guard !queuedTurns.isEmpty, !holdsQueuedTurns else { return nil }
        defer { queuedTurns.removeAll() }
        return AgentTurn.joining(queuedTurns)
    }

    private static func startsTurn(_ event: ClaudeEvent) -> Bool {
        switch event {
        case .userMessage: true
        default: event.isWorkerOutput
        }
    }

    @discardableResult
    private func leaveQueue() -> AgentTurn? {
        guard let turn = waitingTurn else { return nil }
        waitingTurn = nil
        runtime.dequeue(self)
        return turn
    }

    private func performRestart() {
        restartAfterStop = false
        agent.sessionId = nil
        setLastContextTokens(0)
        deferredTurn = nil
        apiFailures = 0
        failedProvidersInTurn.removeAll()
        crashRestarts = 0
        record(notice: .restarted)
        guard !agent.task.isEmpty else {
            agent.status = .idle
            persist()
            return
        }
        beginTurn(with: AgentTurn(agent.task))
    }

    private func requestStop(_ target: AgentStatus) {
        if let turn = leaveQueue(), target != .stopped {
            deferredTurn = turn
        }
        endLiveProcess()
        guard let handle else {
            if agent.status != target {
                agent.status = target
                record(notice: SaturnNotice(stopping: target))
                persist()
            }
            return
        }
        stopTarget = target
        if turnCompletedInProcess, !launchedLive {
            handle.closeInput()
        } else if launchedProvider == .antigravity {
            if handle.processIdentifier > 0 {
                Darwin.kill(handle.processIdentifier, SIGINT)
            } else {
                handle.terminate()
            }
        } else {
            try? handle.send(line: ClaudeEvent.interruptLine(requestID: UUID().uuidString))
        }
        let grace = runtime.stopGracePeriod
        Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard let self, self.handle === handle else { return }
            handle.terminate()
        }
    }

    private func beginTurn(with turn: AgentTurn) {
        deferredTurn = nil
        if runtime.shouldQueue(self) {
            waitingTurn = turn
            runtime.enqueue(self)
            agent.status = .waiting
            persist()
            #if DEBUG
            runtime.debugTrace?.lifecycle("queued", detail: "Concurrency limit \(runtime.maxConcurrentAgents(inProject: agent.projectId)) reached", agent: agent)
            #endif
            return
        }
        launchTurn(with: turn)
    }

    private func launchTurn(with turn: AgentTurn, mayRestoreWorktree: Bool = true) {
        latestReply = nil
        specCardRule.reset()
        var activeTurn = turn
        let initialProvider = ModelCatalog.agentProvider(for: agent.model)
        if runtime.isProviderLimited(initialProvider) || runtime.planLimitDecision(for: agent) == .failover,
           let fallback = runtime.fallbackModel(for: agent.model, failingProvider: initialProvider) {
            activeTurn = switchProvider(from: initialProvider, to: fallback.provider, model: fallback.model, turn: turn)
        } else if shouldRollOverContext {
            activeTurn = rollOverContext(for: activeTurn, previousTokens: lastContextTokens)
        }
        currentTurn = activeTurn
        let provider = ModelCatalog.agentProvider(for: agent.model)
        let executable: URL
        switch provider {
        case .claude:
            guard let claude = runtime.claudeExecutable else {
                fail("Claude Code isn’t available. Check Settings › Tools.")
                return
            }
            executable = claude
        case .antigravity:
            guard let agy = runtime.agyExecutable else {
                fail("Antigravity isn’t available. Check Settings › Tools.")
                return
            }
            executable = agy
        }
        let setup: TurnSetup
        do {
            setup = try runtime.turnSetup(for: agent)
        } catch {
            if case AgentLaunchError.missingWorktree = error, mayRestoreWorktree, runtime.canRestoreWorktree(of: agent) {
                restoreWorktree(thenLaunch: turn)
            } else {
                fail(error.localizedDescription)
            }
            return
        }

        let session: ClaudeLaunch.Session
        if let sessionID = agent.sessionId, transcript.session?.sessionID == sessionID {
            if !agent.hasSessionTotals {
                agent.seedSessionTotals(fromTranscript: log.readLines())
            }
            session = .resume(sessionID)
        } else {
            let sessionID = agent.sessionId ?? UUID().uuidString.lowercased()
            agent.sessionId = provider == .claude ? sessionID : nil
            agent.startSessionTotals()
            session = .new(sessionID)
        }

        let environment: [String: String]
        do {
            environment = try runtime.launchEnvironment(for: agent)
        } catch {
            fail(error.localizedDescription)
            return
        }

        let launch = ClaudeLaunch(
            executable: executable,
            worktree: setup.directory,
            session: session,
            model: agent.model,
            systemPrompt: setup.systemPrompt,
            environment: environment,
            provider: provider,
            readOnly: setup.readOnly,
            additionalDirectories: setup.additionalDirectories,
            extraArguments: setup.extraArguments,
            extraAllowedTools: setup.extraAllowedTools,
            hooks: setup.hooks,
            permissions: setup.permissions,
            askTools: setup.askTools,
            mode: setup.mode,
            agyConfigDirectory: setup.agyConfigDirectory,
            keepsLiveSession: provider == .claude && agent.kind?.keepsLiveSession == true
        )

        do {
            let (handle, output) = try runtime.launcher.launch(launch)
            self.handle = handle
            launchedProvider = provider
            launchedLive = provider == .claude && agent.kind?.keepsLiveSession == true
            launchedModel = agent.model
            awaitingResult = true
            retiring = false
            launchedMode = provider == .claude ? runtime.providerMode : nil
            launchedPermissionMode = provider == .claude ? setup.mode : nil
            launchedFreshSession = if case .new = session { true } else { false }
            permissionModeRefusal = nil
            pendingFailure = nil
            turnCompletedInProcess = false
            apiErrorInProcess = nil
            sessionStartedInProcess = false
            apiRetry = nil
            if provider == .antigravity {
                let imagePaths = agent.id.map { AntigravityLaunch.storeAttachments(activeTurn.images, in: runtime.paths.agentDirectory($0)) } ?? []
                try handle.send(line: AntigravityLaunch.userLine(activeTurn.text, imagePaths: imagePaths))
            } else {
                try handle.send(line: ClaudeEvent.userLine(activeTurn.text, images: activeTurn.images))
            }
            if !turn.isReplay {
                record(line: ClaudeEvent.userLine(turn.text, images: turn.images, includingImageData: false))
            }
            #if DEBUG
            runtime.debugTrace?.launched(launch, turn: activeTurn, agent: agent)
            #endif
            agent.status = .working
            lastOutputAt = .now
            agent.processID = handle.processIdentifier
            agent.lastError = nil
            persist()
            Task { [weak self] in
                for await item in output {
                    self?.receive(item, from: handle)
                }
            }
        } catch {
            handle?.terminate()
            handle = nil
            fail(error.localizedDescription)
        }
    }

    private func receive(_ output: ProcessOutput, from source: AgentProcessHandle) {
        guard source === handle else { return }
        switch output {
        case .line(let line):
            #if DEBUG
            runtime.debugTrace?.received(line, agent: agent)
            #endif
            let events = ClaudeEvent.parse(line: line)
            guard !events.isEmpty else { return }
            if isLiveIdle, events.contains(where: Self.startsTurn) { beginSelfStartedTurn() }
            let now = Date.now
            if lastOutputAt == nil || now.timeIntervalSince(lastOutputAt!) >= 1.0 {
                lastOutputAt = now
            }
            if events.contains(where: \.isWorkerOutput) { lastWorkerOutputAt = now }
            if !events.allSatisfy(\.isPartial) {
                _ = ensureTranscriptLoaded()
                log.append(line)
            }
            for event in events {
                if case .sessionStarted(let info) = event {
                    sessionStartedInProcess = true
                    if launchedProvider == .claude, let launchedModel {
                        runtime.recordClaudeModel(info.model, launchedWith: launchedModel)
                    }
                    if launchedProvider == .antigravity, !info.sessionID.isEmpty, agent.sessionId != info.sessionID {
                        agent.sessionId = info.sessionID
                        persist()
                    }
                    if let mode = launchedMode, case let keySource = info.apiKeySource ?? "unreported", keySource != mode.expectedKeySource {
                        pendingFailure = ProviderError.wrongCredentials(expected: mode, actualSource: keySource).localizedDescription
                        source.kill()
                    }
                    if let requested = launchedPermissionMode, requested.refused(byStartedMode: info.permissionMode) {
                        permissionModeRefusal = "it started in \(info.permissionMode ?? "another") mode instead"
                        source.kill()
                        return
                    }
                }
                applyTranscript(event)
                jobTracker.observe(event)
                specCardRule.observe(event)
                switch event {
                case .assistantText(let text):
                    if !specCardRule.dropsAssistantText { latestReply = text }
                case .toolCall(let call):
                    runtime.toolCalled(agent, call)
                case .apiRetry(let retry):
                    apiRetry = retry
                case .apiError(let error):
                    apiErrorInProcess = error
                    latestReply = nil
                case .contextUsage(let tokens):
                    setLastContextTokens(tokens)
                case .turnCompleted(let result):
                    apiRetry = nil
                    if result.isAPIError {
                        var error = apiErrorInProcess ?? ClaudeAPIError(kind: "unknown", message: result.text ?? "")
                        error.status = error.status ?? result.apiErrorStatus
                        apiErrorInProcess = error
                        latestReply = nil
                    }
                    account(result)
                    if !launchedLive {
                        source.closeInput()
                        killIfLingering(source)
                    }
                    if let reply = latestReply?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty {
                        latestReply = nil
                        runtime.turnReplied(agent, reply)
                    }
                    if launchedLive { handleLiveTurnCompleted(source) }
                default:
                    break
                }
            }
            if backgroundWait != nil { followBackgroundWait(line: line, events: events, source: source) }
        case .exited(let code, let standardError):
            #if DEBUG
            runtime.debugTrace?.processExited(code: code, standardError: standardError, agent: agent)
            #endif
            processEnded(code: code, standardError: standardError)
        }
    }

    private var engineDisplayName: String {
        launchedProvider == .antigravity ? "Antigravity" : "Claude Code"
    }

    private func killIfLingering(_ source: AgentProcessHandle) {
        let grace = runtime.lingerGrace
        Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard let self, self.handle === source, self.stopTarget == nil, self.pendingFailure == nil, self.turnCompletedInProcess else { return }
            if !self.jobTracker.jobs.isEmpty, self.runtime.waitsOnBackgroundWork(self.agent) {
                self.startBackgroundWait(on: source)
                return
            }
            self.record(notice: .stopped, detail: "\(self.engineDisplayName) was still running background tasks after its turn ended, so Saturn ended them.")
            source.kill()
        }
    }

    private func startBackgroundWait(on source: AgentProcessHandle) {
        let cap = runtime.backgroundWorkWaitCap
        backgroundWait = BackgroundWait(source: source, jobs: jobTracker.jobs)
        backgroundWait?.cap = Task { [weak self] in
            try? await Task.sleep(for: cap)
            guard !Task.isCancelled, let self, var wait = self.backgroundWait, wait.source === source, self.handle === source else { return }
            wait.resumeMessage = wait.unfinishedMessage(
                stillRunning: Set(self.jobTracker.jobs.map(\.id)),
                lead: "Saturn waited \(BackgroundWait.describe(cap)) for it, then stopped what was still running:"
            )
            self.backgroundWait = wait
            source.kill()
        }
    }

    private func followBackgroundWait(line: String, events: [ClaudeEvent], source: AgentProcessHandle) {
        guard var wait = backgroundWait, wait.source === source, wait.resumeMessage == nil else { return }
        if events.contains(where: Self.startsTurn) {
            wait.cap?.cancel()
            backgroundWait = nil
            return
        }
        if let (id, ending) = BackgroundJobEnding.parse(line: line) {
            wait.endings[id] = ending
        }
        let running = Set(jobTracker.jobs.map(\.id))
        guard wait.jobs.allSatisfy({ !running.contains($0.id) }) else {
            backgroundWait = wait
            return
        }
        wait.cap?.cancel()
        wait.resumeMessage = wait.finishedMessage()
        backgroundWait = wait
        source.kill()
    }

    private func takeBackgroundResume() -> String? {
        guard let wait = backgroundWait else { return nil }
        backgroundWait = nil
        wait.cap?.cancel()
        if let message = wait.resumeMessage { return message }
        let running = Set(jobTracker.jobs.map(\.id))
        guard wait.jobs.contains(where: { running.contains($0.id) }) else { return wait.finishedMessage() }
        return wait.unfinishedMessage(stillRunning: running, lead: "\(engineDisplayName) exited before it finished:")
    }

    private func account(_ result: TurnResult) {
        let cost = agent.addTurnCost(of: result, continuingProcess: turnCompletedInProcess)
        turnCompletedInProcess = true
        #if DEBUG
        runtime.debugTrace?.turnCompleted(result, costUSD: cost, agent: agent)
        #endif
        agent.inputTokens += result.usage.input
        agent.outputTokens += result.usage.output
        agent.cacheReadTokens += result.usage.cacheRead
        agent.cacheWriteTokens += result.usage.cacheWrite
        persist()
        do {
            try runtime.database.record(UsageEntry(
                projectId: agent.projectId,
                runId: agent.runId,
                agentId: agent.id,
                model: transcript.session?.model ?? agent.model,
                inputTokens: result.usage.input,
                outputTokens: result.usage.output,
                cacheReadTokens: result.usage.cacheRead,
                cacheWriteTokens: result.usage.cacheWrite,
                costUSD: cost,
                recordedAt: .now
            ))
        } catch {
            agent.lastError = "Couldn’t record usage: \(error.localizedDescription)"
        }
        runtime.usageDidChange()
    }

    private func processEnded(code: Int32, standardError: String) {
        let backgroundResume = takeBackgroundResume()
        handle = nil
        retiring = false
        agent.processID = nil
        apiRetry = nil
        log.close()
        defer { runtime.startQueuedTurns(inProject: agent.projectId) }

        if let failure = pendingFailure {
            pendingFailure = nil
            stopTarget = nil
            restartAfterStop = false
            fail(failure)
            return
        }

        if let target = stopTarget {
            stopTarget = nil
            agent.status = target
            record(notice: SaturnNotice(stopping: target))
            persist()
            if restartAfterStop { performRestart() }
            return
        }

        if let requested = launchedPermissionMode, let reason = permissionModeRefusal ?? exitRefusal(of: requested, code: code, standardError: standardError) {
            permissionModeRefusal = nil
            lowerPermissionMode(from: requested, reason: reason)
            return
        }

        if let error = apiErrorInProcess {
            apiErrorInProcess = nil
            recover(from: error)
            return
        }

        if turnCompletedInProcess, launchedLive, !awaitingResult {
            agent.status = .idle
            persist()
            if let next = takeQueuedTurns() { beginTurn(with: next) }
            return
        }

        if turnCompletedInProcess, !launchedLive {
            markTurnSucceeded()
            if let backgroundResume {
                record(notice: .resumed, detail: "Its background work ended or ran out of time, so Saturn resumed it.")
                beginTurn(with: AgentTurn.joining([AgentTurn(backgroundResume)] + [takeQueuedTurns()].compactMap(\.self)))
                return
            }
            if let next = takeQueuedTurns() {
                beginTurn(with: next)
            } else {
                runtime.turnEnded(self)
            }
            return
        }

        let output = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        if code != 0, ProviderFailover.isLimitMessage(output) {
            recover(from: ClaudeAPIError(kind: "rate_limit", status: 429, message: output))
            return
        }
        let message = output.isEmpty ? "\(engineDisplayName) exited with code \(code) before finishing the turn." : output
        if sessionStartedInProcess, crashRestarts < runtime.crashRestartLimit {
            crashRestarts += 1
            record(notice: .retrying, detail: "\(engineDisplayName) stopped unexpectedly, so Saturn restarted the turn. \(message)")
            beginTurn(with: retryTurn())
            return
        }
        crashRestarts = 0
        fail(message)
    }

    private func exitRefusal(of mode: PermissionMode, code: Int32, standardError: String) -> String? {
        guard code != 0, !sessionStartedInProcess, !turnCompletedInProcess, mode.refused(byExitMessage: standardError) else { return nil }
        let line = standardError.split(separator: "\n").first { mode.refused(byExitMessage: String($0)) } ?? standardError.split(separator: "\n").first
        return line.map { $0.trimmingCharacters(in: .whitespaces) } ?? "it exited at start"
    }

    private func lowerPermissionMode(from mode: PermissionMode, reason: String) {
        guard runtime.lowerPermissionMode(of: agent, from: mode) != nil, let turn = currentTurn else {
            fail("Claude Code refused \(mode.title) mode: \(reason)")
            return
        }
        record(notice: .permissionModeLowered, detail: mode.fallbackNotice(reason: reason))
        if launchedFreshSession { agent.sessionId = nil }
        beginTurn(with: turn)
    }

    private var shouldRollOverContext: Bool {
        guard let kind = agent.kind, kind == .commander || kind == .general else { return false }
        let limit = runtime.chatOwnerContextLimit
        return limit > 0 && agent.sessionId != nil && lastContextTokens >= limit
    }

    private func rollOverContext(for turn: AgentTurn, previousTokens: Int) -> AgentTurn {
        let handoff = ContextRollover.handoffTurn(transcript: transcript, currentTurn: turn, previousTokens: previousTokens)
        agent.sessionId = nil
        setLastContextTokens(0)
        record(notice: .restarted, detail: ContextRollover.summary(previousTokens: previousTokens))
        persist()
        return handoff
    }

    private func recover(from error: ClaudeAPIError) {
        if error.isRateLimit {
            failedProvidersInTurn.insert(launchedProvider)
            runtime.markProviderLimited(launchedProvider, reason: error.message)
            if let fallback = runtime.fallbackModel(for: agent.model, failingProvider: launchedProvider),
               !failedProvidersInTurn.contains(fallback.provider) {
                let baseTurn = currentTurn ?? AgentTurn(Self.continuePrompt)
                var handoff = switchProvider(from: launchedProvider, to: fallback.provider, model: fallback.model, turn: baseTurn)
                handoff.isReplay = true
                beginTurn(with: handoff)
                return
            }
        }
        guard error.isTransient else {
            apiFailures = 0
            failedProvidersInTurn.removeAll()
            fail("\(error.summary). \(error.message)")
            return
        }
        let delays = runtime.apiRetryDelays
        apiFailures += 1
        guard apiFailures <= delays.count else {
            apiFailures = 0
            failedProvidersInTurn.removeAll()
            fail("\(error.summary), and \(delays.count) retries didn’t get through. \(error.message)")
            return
        }
        let until = runtime.coolDown(for: delays[apiFailures - 1], provider: launchedProvider)
        let time = until.formatted(date: .omitted, time: .standard)
        record(notice: .retrying, detail: "\(error.summary). Trying again at \(time) (retry \(apiFailures) of \(delays.count)).")
        agent.lastError = error.message
        beginTurn(with: retryTurn())
    }

    private func switchProvider(
        from source: AgentProvider,
        to target: AgentProvider,
        model: String,
        turn: AgentTurn
    ) -> AgentTurn {
        let title = ModelCatalog.title(for: model, in: runtime.modelProviders)
        let handoff = ProviderFailover.handoffTurn(
            from: source,
            to: target,
            newModelTitle: title,
            transcript: transcript,
            currentTurn: turn
        )
        agent.sessionId = nil
        setLastContextTokens(0)
        agent.model = model
        agent.lastError = nil
        record(notice: .providerSwitched, detail: ProviderFailover.switchSummary(from: source, to: target, newModelTitle: title))
        persist()
        runtime.recordProviderFailover(for: agent, from: source, to: target, newModel: model)
        return handoff
    }

    private func retryTurn() -> AgentTurn {
        sessionStartedInProcess ? AgentTurn(Self.continuePrompt) : (currentTurn ?? AgentTurn(Self.continuePrompt))
    }

    private func restoreWorktree(thenLaunch turn: AgentTurn) {
        agent.status = .working
        record(notice: .restoringWorktree, detail: "\(agent.worktreePath ?? "The worktree") was missing, so Saturn is recreating it from \(agent.branch ?? "its branch").")
        persist()
        isRestoringWorktree = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isRestoringWorktree = false }
            do {
                try await self.runtime.restoreWorktree(of: self)
                guard self.agent.status == .working, self.handle == nil else { return }
                self.launchTurn(with: turn, mayRestoreWorktree: false)
            } catch {
                guard self.agent.status != .failed else { return }
                self.fail("The worktree for \(self.agent.name) is missing and couldn’t be restored. \(error.localizedDescription)")
            }
        }
    }

    private func fail(_ message: String) {
        agent.status = .failed
        agent.lastError = message
        queuedTurns.removeAll()
        record(notice: .failed, detail: message)
        log.close()
        persist()
        runtime.turnEnded(self)
    }

    private func record(notice: SaturnNotice, detail: String? = nil) {
        #if DEBUG
        runtime.debugTrace?.lifecycle(notice.rawValue, detail: detail, agent: agent)
        #endif
        record(line: ClaudeEvent.noticeLine(notice, detail: detail))
    }

    private func record(line: String) {
        log.append(line)
        if handle == nil {
            log.close()
        }
        if var loaded = _transcript {
            for event in ClaudeEvent.parse(line: line) {
                loaded.apply(event)
            }
            _transcript = loaded
            transcriptVersion &+= 1
        }
    }

    private func persist() {
        agent.updatedAt = .now
        do {
            try runtime.database.save(agent)
        } catch {
            agent.lastError = "Couldn’t save agent state: \(error.localizedDescription)"
        }
    }
}
