import Foundation

public enum ChatSessionError: Error, LocalizedError, Equatable {
    case proposalClosed
    case setupClosed
    case runInProgress
    case remoteOnboarding
    case globalOnboarding
    case onboardingDuringRun
    case archivedChat
    case clearOnlyMainChats

    public var errorDescription: String? {
        switch self {
        case .proposalClosed: "This proposal was already started or dismissed."
        case .setupClosed: "This setup was already applied or dismissed."
        case .runInProgress: "A run for this request is still going. Wait for it to end, or cancel it first."
        case .remoteOnboarding: "Remote projects can’t be onboarded with the Commander."
        case .globalOnboarding: "\(AppDatabase.globalProjectName) is not a repository, so it has no setup or onboarding."
        case .onboardingDuringRun: "Onboarding can’t restart while a run in this chat is going. Wait for it to end, or cancel it first."
        case .clearOnlyMainChats: "/clear works only in a project’s Commander chat or a General chat, not in a task’s Pilot chat."
        case .archivedChat: "This Commander chat is in history and read-only. Talk with the Commander in the project’s current Commander chat."
        }
    }
}

@MainActor
public final class ChatSession {
    public let runtime: AgentRuntime
    public let engine: RunEngine
    public let driver: AgentRunDriver
    public let titler: ChatTitler
    public let capabilities: HostCapabilityMonitor
    public private(set) lazy var taskReport = TaskReport(chat: self)
    var database: AppDatabase { runtime.database }
    var pendingPlanNotes: [Int64: PlanOptionsNote] = [:]
    var pendingSpecNotes: [Int64: [String]] = [:]
    public internal(set) var guest: GuestCommander?
    var startingDependents: Set<Int64> = []

    public init(runtime: AgentRuntime, engine: RunEngine, driver: AgentRunDriver, titler: ChatTitler? = nil) {
        self.runtime = runtime
        self.engine = engine
        self.driver = driver
        self.titler = titler ?? ChatTitler(runtime: runtime)
        self.capabilities = HostCapabilityMonitor(database: runtime.database) { [weak runtime] project in
            if let override = HostCapabilityMonitor.probeOverride.withLock({ $0 }) { return try await override(project) }
            return try await HostCapabilityProbe(project: project, runner: CommandRunner(environment: runtime?.processEnvironment ?? [:])).probe()
        }
        runtime.observeReplies { [weak self] agent, reply in self?.record(reply: reply, from: agent) }
        runtime.observeTurnEnds { [weak self] session in self?.cleanUpAfterOwnerTurn(session) }
        driver.engine = engine
        driver.taskHost = self
        engine.pilotShouldHandle = { [weak self] run, hold, brief in self?.handOff(hold, of: run, brief: brief) }
        engine.mergeFailed = { [weak self] run, error in self?.handOffMergeFailure(of: run, error: error) }
        engine.merged = { [weak self] run in
            Task { [weak self] in await self?.startReadyDependents(afterMerging: run.taskId) }
        }
        taskReport.start()
    }

    func handOff(_ hold: RunHold, of run: Run, brief: String) {
        let note = "\(hold.message) — Saturn asked the Pilot to fix it before asking you."
        tellOwner(brief, note: note, runId: run.id, taskId: run.taskId)
    }

    func handOffMergeFailure(of run: Run, error: String) {
        guard (try? database.chatOwner(taskId: run.taskId)) != nil else { return }
        tellOwner(Self.mergeFailureBrief(run, error: error), note: "Merging “\(run.title)” failed — Saturn sent the error to the Pilot.", runId: run.id, taskId: run.taskId)
    }

    static func mergeFailureBrief(_ run: Run, error: String) -> String {
        """
        Saturn note (not written by the user): the user clicked Merge for run \(run.id ?? 0) “\(run.title)” and it failed. The user saw this error too.

        Branch: \(run.deliveryBranch ?? "unknown")
        Base: \(run.baseBranch ?? "the base branch")
        Error:
        \(error)

        Fix it on the branch: tell the builders what to change with `\(HandoffTool.messageAgent.qualifiedName)`, start new agents with `\(HandoffTool.spawnAgent.qualifiedName)`, or change the code yourself after `\(HandoffTool.openWorktree.qualifiedName)`. Then tell the user it is ready to merge again. If your first fix doesn’t work, try a different one. Only if you can’t fix it, ask the user with `\(HandoffTool.askHuman.qualifiedName)`, saying what you tried and exactly what you need.
        """
    }

    private func tellOwner(_ brief: String, note: String, runId: Int64?, taskId: Int64) {
        guard let task = try? database.task(id: taskId), let project = try? database.project(id: task.projectId) else { return }
        logged("posting a note") { try database.insert(ChatMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: note, runId: runId, createdAt: .now)) }
        Task { [weak self] in
            guard let self else { return }
            try? await driver.ensureServer()
            guard let session = try? ownerSession(for: task, in: project) else { return }
            #if DEBUG
            runtime.debugTrace?.chatMessage(brief, direction: "saturn_to_agent", chat: "owner", agent: session.agent)
            #endif
            session.send(brief)
        }
    }

    @discardableResult
    public func createRequest(
        _ text: String, attachments: [ChatAttachment] = [], in project: Project,
        chatModel: String? = nil, chatEffort: ChatEffort? = nil, kind: RequestKind = .chat, now: Date = .now
    ) async throws -> Chat {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let projectId = project.id, !typed.isEmpty || !attachments.isEmpty else { throw AgentError.emptyTask }
        var task = kind == .task
            ? try database.insert(Chat(projectId: projectId, title: "", body: "", source: .chat, status: .incoming, kind: .task, createdAt: now, updatedAt: now))
            : try database.startNewMainChat(projectId: projectId, reusingEmpty: true, now: now)
        task.title = Self.title(text: typed, attachments: attachments)
        task.body = ChatAttachment.prompt(text: typed, attachments: attachments)
        task.chatModel = chatModel
        task.chatEffort = chatEffort
        task.createdAt = now
        task.updatedAt = now
        try database.save(task)
        let source = Self.titleSource(text: typed, attachments: attachments)
        if !source.isEmpty {
            Task { [titler] in await titler.generateTitle(for: task, text: source) }
        }
        try await send(typed, attachments: attachments, to: task, in: project, now: now)
        return task
    }

    @discardableResult
    public func openOnboarding(in project: Project, scan: ProjectScan, now: Date = .now) async throws -> Chat {
        guard !project.isGlobal else { throw ChatSessionError.globalOnboarding }
        guard let projectId = project.id else { throw AgentError.emptyTask }
        if let open = try database.openOnboardingChat(projectId: projectId) { return open }
        let summary = scan.onboardingSummary
        var chat = try database.startNewMainChat(projectId: projectId, reusingEmpty: true, now: now)
        chat.title = "Set up \(project.name)"
        chat.body = summary
        chat.isOnboarding = true
        chat.createdAt = now
        chat.updatedAt = now
        try database.save(chat)
        guard let chatId = chat.id else { return chat }
        try database.insert(ChatMessage(projectId: projectId, taskId: chatId, kind: .note, text: summary, createdAt: now))
        try await driver.ensureServer()
        let session = try ownerSession(for: chat, in: project)
        session.send(Self.onboardingPrompt(summary))
        return chat
    }

    static func onboardingPrompt(_ summary: String) -> String {
        "Saturn note (not written by the user): Saturn just opened this project and ran its deterministic setup. Onboard the project as your onboarding instructions describe.\n\n\(summary)"
    }

    static func restartedOnboardingPrompt(_ summary: String) -> String {
        "Saturn note (not written by the user): the user restarted onboarding with /onboarding, and Saturn ran its deterministic setup again. This chat is now an onboarding chat. Onboard the project from the start as your onboarding instructions describe, even if it was onboarded before.\n\n\(summary)"
    }

    public func checkCanRerunOnboarding(_ chat: Chat, in project: Project) throws {
        guard !project.isGlobal else { throw ChatSessionError.globalOnboarding }
        guard let chatId = chat.id else { throw ChatActionError.notFound }
        guard !project.isRemote else { throw ChatSessionError.remoteOnboarding }
        guard !(try hasActiveRun(taskId: chatId)) else { throw ChatSessionError.onboardingDuringRun }
    }

    @discardableResult
    public func rerunOnboarding(in chat: Chat, project: Project, scan: ProjectScan, now: Date = .now) async throws -> Chat {
        try checkCanRerunOnboarding(chat, in: project)
        guard let chatId = chat.id, var current = try database.setOnboarding(chatId: chatId, at: now) else { throw ChatActionError.notFound }
        if current.isClosed || current.isFinished {
            current = try database.setClosed(taskId: chatId, reason: nil, at: now) ?? current
            driver.closingTasks.remove(chatId)
        }
        let summary = scan.onboardingSummary
        try database.insert(ChatMessage(projectId: current.projectId, taskId: chatId, kind: .note, text: "Onboarding restarted\n\n\(summary)", createdAt: now))
        try await driver.ensureServer()
        let session = try ownerSession(for: current, in: project)
        session.send(Self.restartedOnboardingPrompt(summary))
        return current
    }

    public func applySetup(_ message: ChatMessage, in project: Project, now: Date = .now) throws -> [SetupFile] {
        var current = try openSetup(message)
        guard let proposal = current.setupProposal else { throw ChatSessionError.setupClosed }
        let wasEmpty = ProjectScanner.scanFiles(repository: project.filesRoot).isEffectivelyEmpty
        let files = try proposal.apply(to: project.filesRoot, now: now)
        current.status = .applied
        try database.save(current)
        if let task = try database.task(id: current.taskId), let session = ownerSession(for: task) {
            if !wasEmpty { driver.ratingStarted(taskId: current.taskId, at: now) }
            session.send(Self.setupAppliedNote(files, emptyRepo: wasEmpty))
        }
        return files
    }

    static func setupAppliedNote(_ files: [SetupFile], emptyRepo: Bool) -> String {
        let applied = "Saturn note (not written by the user): the user applied your setup. Saturn wrote \(files.map(\.path).joined(separator: ", ")) and reloaded the project config. Confirm briefly what changed"
        guard !emptyRepo else {
            return "\(applied). Don't rate the repo, because it has no source code yet: onboarding is finished. You can mention that the user can type `/rate-repo` once there is code."
        }
        return "\(applied), then finish onboarding by rating the repo: invoke the `\(SaturnSkills.qualifiedRateRepo)` skill with the Skill tool and end with `\(HandoffTool.postRepoRating.qualifiedName)`."
    }

    public func dismissSetup(_ message: ChatMessage) throws {
        var current = try openSetup(message)
        current.status = .dismissed
        try database.save(current)
    }

    private func openSetup(_ message: ChatMessage) throws -> ChatMessage {
        guard let id = message.id, let current = try database.chatMessage(id: id),
              current.kind == .setupProposal, current.status == .open else { throw ChatSessionError.setupClosed }
        return current
    }

    static func titleSource(text: String, attachments: [ChatAttachment]) -> String {
        guard text.isEmpty else { return text }
        return attachments.lazy.compactMap(\.pastedText)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }

    public func send(
        _ text: String, attachments: [ChatAttachment] = [], to task: Chat, in project: Project, now: Date = .now
    ) async throws {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let taskId = task.id, !body.isEmpty || !attachments.isEmpty else { return }
        try await driver.ensureServer()
        if let current = try database.task(id: taskId), current.isMainChat, current.isArchived { throw ChatSessionError.archivedChat }
        if let guest, guest.isRemote(task) {
            try await sendToGuest(body, attachments: attachments, to: task, guest: guest, now: now)
            return
        }
        let session = try ownerSession(for: task, in: project)
        if let current = try database.task(id: taskId), current.isClosed || current.isFinished {
            try database.setClosed(taskId: taskId, reason: nil, at: now)
            driver.closingTasks.remove(taskId)
        }
        let pendingUpdates = try pendingTaskUpdatesNote(taskId: taskId)
        let message = try database.insert(ChatMessage(
            projectId: task.projectId, taskId: taskId, kind: .user, text: body, createdAt: now,
            attachments: try ChatAttachmentStore(paths: runtime.paths).store(attachments)
        ))
        if SaturnSkills.isRateRepo(body) { driver.ratingStarted(taskId: taskId, at: now) }
        try resumeIfStopped(chatId: taskId)
        let prompt = ChatAttachment.prompt(text: SaturnSkills.qualifyingCommand(body), attachments: attachments)
        #if DEBUG
        runtime.debugTrace?.chatMessage(body, direction: "user_to_agent", chat: "owner", agent: session.agent, at: now)
        #endif
        let notes = [
            takePlanNote(chatId: taskId),
            takeSpecNotes(chatId: taskId),
            pendingUpdates,
            driver.rejectionNote(projectId: task.projectId, taskId: taskId),
            try statusNote(taskId: taskId),
        ].compactMap(\.self)
        let status = notes.isEmpty ? "" : (prompt.isEmpty ? "" : "\n\n---\n") + notes.joined(separator: "\n\n---\n")
        session.send(prompt + status, images: attachments.filter(\.isImage), messageId: message.id)
    }

    private func sendToGuest(_ body: String, attachments: [ChatAttachment], to task: Chat, guest: GuestCommander, now: Date) async throws {
        guard let taskId = task.id else { return }
        let pendingUpdates = try pendingTaskUpdatesNote(taskId: taskId)
        let message = try database.insert(ChatMessage(
            projectId: task.projectId, taskId: taskId, kind: .user, text: body, createdAt: now,
            attachments: try ChatAttachmentStore(paths: runtime.paths).store(attachments)
        ))
        let prompt = ChatAttachment.prompt(text: SaturnSkills.qualifyingCommand(body), attachments: attachments)
        let notes = [takePlanNote(chatId: taskId), takeSpecNotes(chatId: taskId), pendingUpdates].compactMap(\.self)
        let status = notes.isEmpty ? "" : (prompt.isEmpty ? "" : "\n\n---\n") + notes.joined(separator: "\n\n---\n")
        do {
            try await guest.sendTurn(prompt + status, attachments: attachments.filter(\.isImage), chat: task, excluding: message.id)
        } catch {
            _ = try? database.insert(ChatMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: error.localizedDescription, createdAt: .now))
            throw error
        }
    }

    public func deliverSpecFeedback(_ message: String, taskId: Int64, now: Date = .now) async throws {
        guard let task = try database.task(id: taskId), let project = try database.project(id: task.projectId) else { return }
        try await driver.ensureServer()
        let session = try ownerSession(for: task, in: project)
        try database.insert(ChatMessage(projectId: task.projectId, taskId: taskId, kind: .specFeedback, text: message, createdAt: now))
        #if DEBUG
        runtime.debugTrace?.chatMessage(message, direction: "user_to_agent", chat: "owner", agent: session.agent, at: now)
        #endif
        session.send(SpecFeedback.chatOwnerPrompt(message))
    }

    static func title(text: String, attachments: [ChatAttachment]) -> String {
        if !text.isEmpty { return NewChat.title(for: text) }
        if let pasted = attachments.lazy.compactMap(\.pastedText).first(where: { !NewChat.title(for: $0).isEmpty }) {
            return NewChat.title(for: pasted)
        }
        return "Image"
    }

    @discardableResult
    public func close(_ task: Chat, as reason: RequestCloseReason, in project: Project, git: GitClient, now: Date = .now) async throws -> Chat {
        guard let taskId = task.id, try database.task(id: taskId) != nil else { throw RunEngineError.invalidState("The request is gone.") }
        guard !(try hasActiveRun(taskId: taskId)) else { throw ChatSessionError.runInProgress }
        for agent in try database.requestAgents(taskId: taskId) {
            guard let session = runtime.session(for: agent) else { continue }
            try await runtime.delete(session, in: project, git: git, deleteBranch: true)
        }
        guard !(try hasActiveRun(taskId: taskId)), let closed = try database.setClosed(taskId: taskId, reason: reason, at: now) else {
            throw ChatSessionError.runInProgress
        }
        await driver.specReviews?.endSpecReview(taskId: taskId)
        return closed
    }

    @discardableResult
    public func finish(_ task: Chat, now: Date = .now) throws -> Chat {
        guard let taskId = task.id else { throw ChatActionError.notFound }
        guard !(try hasActiveRun(taskId: taskId)) else { throw ChatSessionError.runInProgress }
        guard let finished = try database.setFinished(taskId: taskId, at: now) else { throw ChatActionError.notFound }
        return finished
    }

    public func deleteAgentsOfClosedRequests(in project: Project, git: GitClient) async {
        guard let projectId = project.id, let tasks = try? database.closedTasks(projectId: projectId) else { return }
        for taskId in tasks.compactMap(\.id) {
            await deleteAgents(ofClosedTask: taskId, in: project, git: git)
        }
    }

    func deleteAgents(ofClosedTask taskId: Int64, in project: Project, git: GitClient) async {
        guard (try? database.task(id: taskId))??.isClosed == true, (try? hasActiveRun(taskId: taskId)) == false,
              guest?.isGuestChat(taskId) != true else { return }
        for agent in (try? database.requestAgents(taskId: taskId)) ?? [] {
            guard let session = runtime.session(for: agent) else { continue }
            await logged("deleting an agent") { try await runtime.delete(session, in: project, git: git, deleteBranch: true) }
        }
    }

    func cleanUpAfterOwnerTurn(_ session: AgentSession) {
        guard session.agent.ownsChat, let taskId = session.agent.taskId, driver.closingTasks.remove(taskId) != nil,
              let project = try? database.project(id: session.agent.projectId), let git = try? driver.requireGit(for: project) else { return }
        Task { await deleteAgents(ofClosedTask: taskId, in: project, git: git) }
    }

    func hasActiveRun(taskId: Int64) throws -> Bool {
        try database.runs(taskId: taskId).contains { (engine.runs[$0.id ?? -1] ?? $0).isActive }
    }

    public func ownerSession(for task: Chat) -> AgentSession? {
        guard let taskId = task.id, let agent = try? database.chatOwner(taskId: taskId) else { return nil }
        return runtime.session(for: agent)
    }

    public func workingSessions(for task: Chat) -> [AgentSession] {
        guard let taskId = task.id else { return [] }
        let activeLoaded = runtime.activeLoadedSessionsByID()
        guard !activeLoaded.isEmpty, let agents = try? database.workerAgents(taskId: taskId) else { return [] }
        return agents.compactMap { $0.id.flatMap { activeLoaded[$0] } }
    }

    @discardableResult
    public func start(_ proposal: ChatMessage, in project: Project) async throws -> Run {
        let current = try openProposal(proposal)
        let launch = RunLaunch(taskId: current.taskId, title: current.title, brief: current.text)
        let run = try await start(launch, in: project) { _ = try self.openProposal(proposal) }
        var started = try database.chatMessage(id: current.id ?? -1) ?? current
        started.status = .started
        started.runId = run.id
        try database.save(started)
        return run
    }

    @discardableResult
    public func approveSpec(taskId: Int64, in project: Project) async throws -> Run {
        guard let task = try database.task(id: taskId) else { throw RunEngineError.invalidState("The request is gone.") }
        if task.isMainChat {
            let created = try await approveMainChatSpec(chatId: taskId, draftId: nil, in: project)
            guard let run = try created.id.flatMap({ try database.runs(taskId: $0).last }) else { throw RunEngineError.invalidState("The task’s run didn’t start.") }
            return run
        }
        guard !(try hasActiveRun(taskId: taskId)) else { throw ChatSessionError.runInProgress }
        try refuseDeniedSpec(chatId: taskId, draftId: nil)
        let store = SpecStore(paths: runtime.paths, database: database)
        guard FileManager.default.fileExists(atPath: store.draftURL(projectId: task.projectId, taskId: taskId).path),
              let document = try store.draft(projectId: task.projectId, taskId: taskId) else { throw SpecReviewError.noDraft }
        guard document.status == .draft || document.status == .rejected || document.status == .approved else { throw SpecReviewError.committed }
        if let proposal = try openProposal(taskId: taskId) {
            return try await approving(document, in: task) { try await start(proposal, in: project) }
        }
        let launch = RunLaunch(taskId: taskId, title: document.title, brief: Self.brief(for: document))
        return try await approving(document, in: task) { try await start(launch, in: project) {} }
    }

    private func approving(_ document: SpecDocument, in task: Chat, start: () async throws -> Run) async throws -> Run {
        try setSpecStatus(.approved, of: document, in: task)
        do {
            return try await start()
        } catch {
            logged("restoring the spec status") { try setSpecStatus(document.status, of: document, in: task) }
            throw error
        }
    }

    static func brief(for document: SpecDocument) -> String {
        var parts = [document.summary.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
        if !document.acceptanceCriteria.isEmpty {
            parts.append("Acceptance criteria:\n" + document.acceptanceCriteria.map { "- \($0.text)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    struct RunLaunch {
        var taskId: Int64
        var title: String?
        var brief: String
    }

    public func startRun(on chat: Chat, title: String?, brief: String?, in project: Project) async throws -> Run {
        guard let taskId = chat.id else { throw RunEngineError.invalidState("The request is gone.") }
        return try await start(RunLaunch(taskId: taskId, title: title, brief: brief ?? chat.body), in: project) {}
    }

    func start(_ launch: RunLaunch, in project: Project, recheck: () throws -> Void) async throws -> Run {
        let taskId = launch.taskId
        guard try database.task(id: taskId) != nil else { throw RunEngineError.invalidState("The request is gone.") }
        guard try !database.runs(taskId: taskId).contains(where: \.isActive) else { throw ChatSessionError.runInProgress }
        let config = ProjectConfigLoader.load(repository: project.filesRoot)
        try await clearPreviousRunAgents(taskId: taskId, in: project)
        let adapted = await capabilities.expectations(for: project, testing: config.testing)
        try recheck()
        guard let task = try database.task(id: taskId) else { throw RunEngineError.invalidState("The request is gone.") }
        guard try !database.runs(taskId: taskId).contains(where: \.isActive) else { throw ChatSessionError.runInProgress }
        let owner = try database.chatOwner(taskId: taskId)
        let spec = try pendingSpec(taskId: taskId, projectId: task.projectId)
        if task.isClosed || task.isFinished {
            try database.setClosed(taskId: taskId, reason: nil, at: .now)
        }
        let crew = spec.map { PipelineCrew(workers: $0.workers, config: config) } ?? .standard
        let run = try engine.start(task: task, project: project, crew: crew, title: launch.title, brief: launch.brief)
        database.tagConfig(of: run, crew: crew, workers: spec?.workers ?? [], config: config, repository: project.filesRoot)
        record(adapted.expectations, problem: adapted.problem, on: run)
        if let spec {
            try attachSpec(to: run, taskId: taskId, document: spec, project: project, config: config)
            Task { [weak self] in await self?.driver.specReviews?.endSpecReview(taskId: taskId) }
        }
        try database.markSpecDraftStarted(taskId: taskId, runId: run.id)
        if let owner, let runID = run.id {
            runtime.session(for: owner)?.attach(toRun: runID)
        }
        return run
    }

    func record(_ expectations: EffectiveExpectations?, problem: String?, on run: Run) {
        guard let runId = run.id else { return }
        logged("saving effective expectations") { try database.setEffectiveExpectations(expectations, runId: runId) }
        guard let problem else { return }
        logged("posting a note") { try database.insert(ChatMessage(projectId: run.projectId, taskId: run.taskId, kind: .note, text: problem, runId: runId, createdAt: .now)) }
    }

    func setSpecStatus(_ status: SpecStatus, of document: SpecDocument, in task: Chat) throws {
        guard let taskId = task.id else { return }
        let store = SpecStore(paths: runtime.paths, database: database)
        var updated = document
        updated.status = status
        try store.write(updated, to: store.draftURL(projectId: task.projectId, taskId: taskId))
    }

    private func clearPreviousRunAgents(taskId: Int64, in project: Project) async throws {
        let sessions = try database.previousRunAgents(taskId: taskId).compactMap { runtime.session(for: $0) }
        guard !sessions.isEmpty else { return }
        let git = try driver.requireGit(for: project)
        var cleared: [Agent] = []
        for session in sessions {
            let agent = session.agent
            try await runtime.delete(session, in: project, git: git, deleteBranch: false)
            cleared.append(agent)
        }
        let names = cleared.map { database.displayName(of: $0) }.joined(separator: ", ")
        try database.insert(ChatMessage(
            projectId: project.id ?? cleared[0].projectId, taskId: taskId, kind: .note,
            text: "Cleared \(database.previousRunSummary(of: cleared)): \(names)", createdAt: .now
        ))
    }

    public func reject(_ proposal: ChatMessage) throws {
        try dismiss(proposal)
        try driver.rejectSpec(projectId: proposal.projectId, taskId: proposal.taskId)
    }

    public func dismiss(_ proposal: ChatMessage) throws {
        var dismissed = try openProposal(proposal)
        dismissed.status = .dismissed
        try database.save(dismissed)
    }

    private func openProposal(taskId: Int64) throws -> ChatMessage? {
        try database.chatMessages(taskId: taskId).last { $0.kind == .proposal && $0.status == .open }
    }

    private func openProposal(_ proposal: ChatMessage) throws -> ChatMessage {
        guard let id = proposal.id, let current = try database.chatMessage(id: id),
              current.kind == .proposal, current.status == .open || current.status == .starting else { throw ChatSessionError.proposalClosed }
        return current
    }

    func record(reply: String, from agent: Agent) {
        guard let taskId = agent.taskId else { return }
        logged("posting a reply") { try database.insert(ChatMessage(projectId: agent.projectId, taskId: taskId, kind: .agent, text: reply, createdAt: .now)) }
        #if DEBUG
        runtime.debugTrace?.chatMessage(reply, direction: "agent_to_user", chat: "owner", agent: agent)
        #endif
    }

    func ownerSession(for task: Chat, in project: Project, seeding: Bool = true) throws -> AgentSession {
        if let session = ownerSession(for: task) { return session }
        guard let taskId = task.id else { throw AgentError.emptyTask }
        let session = try runtime.createChatOwner(in: project, taskId: taskId, model: task.chatModel)
        if seeding { seed(session, for: task) }
        return session
    }

    func seed(_ session: AgentSession, for task: Chat) {
        if let seed = seedPrompt(for: task) { session.send(seed) }
    }

    func pendingTaskUpdatesNote(taskId: Int64) throws -> String? {
        let messages = try database.chatMessages(taskId: taskId)
        var updates: [String] = []
        for message in messages.reversed() {
            if message.kind == .user || message.kind == .agent { break }
            guard message.kind == .note,
                  message.title == SpecDraftNotes.approvedTitle || TaskReport.wokeCommander(message, database: database) == false else { continue }
            updates.append("- \(message.text)")
        }
        guard !updates.isEmpty else { return nil }
        return "Saturn task updates since your last turn (not written by the user):\n" + updates.reversed().joined(separator: "\n")
    }

    func statusNote(taskId: Int64) throws -> String? {
        let runs = try database.runs(taskId: taskId).map { engine.runs[$0.id ?? -1] ?? $0 }
        guard let run = runs.last(where: \.isActive) ?? runs.last, let runID = run.id else { return nil }
        let step = run.currentStep.map { RunTimeline.title(ofStep: $0, in: engine.pipeline(for: run)) }
        var lines = ["Saturn status (not written by the user): run “\(run.title)” is \(Self.describe(run.status))\(step.map { run.isActive ? " at “\($0)”" : "" } ?? ""), \(run.costUSD.formatted(.currency(code: "USD"))) spent."]
        if run.isActive {
            let agents = try database.agents(inProject: run.projectId).filter { $0.runId == runID && $0.taskId != taskId && $0.archivedAt == nil }
            if !agents.isEmpty {
                lines.append("Agents: " + agents.map { "\(database.displayName(of: $0)) (\($0.kind?.rawValue ?? $0.role), \(Self.describe($0.status)))" }.joined(separator: "; ") + ".")
            }
            if let hold = engine.holds[runID], hold.isPilotFixing {
                lines.append("It is waiting for you to fix \(Self.describe(hold.reason)), then call `\(HandoffTool.resolveRunHold.qualifiedName)` with run_id \(runID).")
            } else if let hold = engine.holds[runID] {
                lines.append("It is waiting for the user: \(Self.describe(hold.reason)).")
            }
        } else if let outcome = run.outcome, !outcome.isEmpty {
            lines.append("Outcome: \(outcome)")
        }
        return lines.joined(separator: "\n")
    }

    static func describe(_ status: RunStatus) -> String {
        switch status {
        case .pending: "starting"
        case .running: "running"
        case .waitingOnYou: "waiting for the user"
        case .paused: "paused"
        case .interrupted: "interrupted"
        case .queuedToMerge: "queued to merge"
        case .succeeded: "finished"
        case .failed: "failed"
        case .cancelled: "cancelled"
        }
    }

    static func describe(_ status: AgentStatus) -> String {
        switch status {
        case .idle: "idle"
        case .working: "working"
        case .needsInput: "needs input"
        case .waiting: "queued"
        case .reviewing: "reviewing"
        case .paused: "paused"
        case .interrupted: "interrupted"
        case .stopped: "stopped"
        case .takenOver: "taken over by the user"
        case .failed: "failed"
        }
    }

    static func describe(_ reason: HoldReason) -> String {
        switch reason {
        case .approval: "an approval step"
        case .loopLimit: "deciding whether to loop again"
        case .stepFailed: "a failed step"
        case .timedOut: "a timed-out step"
        case .gates: "a decision on gate findings"
        case .planLimit: "a plan limit to reset"
        }
    }
}

public enum RepoRatingError: Error, LocalizedError, Equatable {
    case notFound
    case unknownFixes([String])
    case noFixes

    public var errorDescription: String? {
        switch self {
        case .notFound: "This rating no longer exists."
        case .unknownFixes(let ids): "This rating has no fix \(ids.map { "“\($0)”" }.joined(separator: ", "))."
        case .noFixes: "Pick at least one fix."
        }
    }
}

extension ChatSession {
    public func rerateRepo(in chat: Chat, project: Project, now: Date = .now) async throws {
        try await send(SaturnSkills.rateRepoCommand, to: chat, in: project, now: now)
    }

    @discardableResult
    public func startFixChats(ratingId: Int64, fixIds: [String], now: Date = .now) async throws -> [Int64] {
        guard let rating = try database.repoRating(id: ratingId), let project = try database.project(id: rating.projectId) else {
            throw RepoRatingError.notFound
        }
        var seen = Set<String>()
        let ids = fixIds.filter { seen.insert($0).inserted }
        guard !ids.isEmpty else { throw RepoRatingError.noFixes }
        let unknown = ids.filter { rating.fix($0) == nil }
        guard unknown.isEmpty else { throw RepoRatingError.unknownFixes(unknown) }
        var chats: [Int64] = []
        for id in ids {
            if let existing = rating.startedChats[id] {
                chats.append(existing)
                continue
            }
            guard let fix = rating.fix(id) else { continue }
            let chat = try await createFixTask(fix.prompt, parentChatId: rating.taskId, in: project, now: now)
            guard let chatId = chat.id else { continue }
            try database.recordStartedChats([id: chatId], ratingId: ratingId)
            chats.append(chatId)
        }
        return chats
    }
}
