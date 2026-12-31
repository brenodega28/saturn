import Foundation
import GRDB

public enum RunDriverError: Error, LocalizedError, Equatable {
    case notReady(String)
    case missingAgent(String)
    case agentFailed(agent: String, message: String)
    case setupFailed(agent: String, message: String)
    case checksFailed(rounds: Int, details: String)
    case missingHandoff(agent: String, tool: String)
    case mergeConflict(branch: String, files: [String])
    case unsafeMerge(String)
    case noRemote(String)
    case worktreeFailed(String)

    public var isInfrastructure: Bool {
        switch self {
        case .agentFailed, .missingHandoff, .worktreeFailed: true
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .notReady(let reason):
            reason
        case .missingAgent(let step):
            "The step “\(step)” doesn’t say which agent runs it: pilot, builder or checker."
        case .agentFailed(let agent, let message):
            "\(agent) failed: \(message)"
        case .checksFailed(let rounds, let details):
            "Checks still fail after \(rounds) round\(rounds == 1 ? "" : "s").\n\n\(details)"
        case .setupFailed(let agent, let message):
            "The setup script failed in \(agent)’s worktree. \(message)\nFix the script in Settings › Workspaces before retrying."
        case .missingHandoff(let agent, let tool):
            "\(agent) ended its turn twice without calling \(tool)."
        case .mergeConflict(let branch, let files):
            "Merging \(branch) conflicts in \(files.joined(separator: ", "))."
        case .unsafeMerge(let reason):
            reason
        case .noRemote(let reason):
            reason
        case .worktreeFailed(let reason):
            "Saturn couldn’t set up the worktree. \(reason)"
        }
    }
}

enum ExpectedHandoff: Equatable {
    case plan
    case verdict
    case result

    var tool: HandoffTool {
        switch self {
        case .plan: .submitPlan
        case .verdict: .submitVerdict
        case .result: .submitResult
        }
    }
}

@MainActor
public final class AgentRunDriver: RunDriver, HandoffSink {
    public let runtime: AgentRuntime
    public var gitProvider: @MainActor () -> GitClient? = { nil }
    public var willRemoveWorktree: @MainActor (URL) async -> Void = { _ in }
    public var pollInterval: Duration = .milliseconds(250)
    public var memoryUpdater: (any MemoryUpdating)?
    public var onFinishProgress: (@MainActor () -> Void)?
    public internal(set) var finishProgress: [Int64: FinishProgress] = [:]
    var memoryUpdates: [Int64: Task<Void, Never>] = [:]

    private var plans: [Int64: (runId: Int64?, plan: Plan)] = [:]
    var verdicts: [Int64: Verdict] = [:]
    var results: [Int64: String] = [:]
    private var activePlanSteps: [Int64: (runId: Int64, prompt: String)] = [:]
    private var activeCheckers: Set<Int64> = []
    private var heldPlanOwners: [Int64: AgentSession] = [:]
    var awaitingOwner: Set<Int64> = []
    public var questionReminderDelay: Duration = .seconds(300)
    var questionReminders: [Int64: UUID] = [:]
    var failedCorrections: [Int64: Int] = [:]
    public var packageRegistry: any PackageRegistry = PublicPackageRegistry()
    private var serverStart: Task<SaturnMCPServer, Error>?
    var specCommits: [Int64: Task<Void, Error>] = [:]
    var closingTasks: Set<Int64> = []
    var ratingStarts: [Int64: Date] = [:]
    public weak var specReviews: (any SpecReviewHost)?
    public weak var chatRouting: (any ChatRouting)?
    public weak var taskHost: (any TaskHost)?
    public weak var remoteTasks: (any RemoteTaskRouting)?
    public weak var engine: RunEngine?
    public weak var mergeQueue: MergeQueue?
    public weak var projectHost: (any ProjectManagementHost)?
    var pendingProjectActions: [Int64: PendingProjectAction] = [:]
    public weak var appHost: (any AppToolHost)?
    public weak var envHost: (any EnvToolHost)?
    var pendingAppActions: [Int64: PendingAppAction] = [:]
    public var daemonID: DaemonID?
    private(set) lazy var questionRelay = QuestionRelay { [weak self] runId, batch in self?.deliverQuestions(batch, runId: runId) }

    public init(runtime: AgentRuntime) {
        self.runtime = runtime
        runtime.handoffTools = { [weak self] agent in self?.tools(for: agent) ?? [] }
        runtime.waitsOnBackgroundWork = { [weak self] agent in self?.waitsOnBackgroundWork(agent) ?? false }
        runtime.onceAnswered = { [weak self] request, decision in self?.onceAnswered(request, decision: decision) }
        runtime.observeTurnEnds { [weak self] session in self?.reportToSpawner(session) }
    }

    public func ensureServer() async throws {
        if runtime.mcpServer != nil { return }
        let start = serverStart ?? Task { try await SaturnMCPServer.start(sink: self, hooks: self) }
        serverStart = start
        runtime.mcpServer = try await start.value
    }

    func tools(for agent: Agent) -> Set<HandoffTool> {
        if agent.kind == .merger { return HandoffTool.mergerTools }
        let ownsChat = agent.ownsChat
        if ownsChat, let request = mainChat(of: agent) {
            var tools = commanderTools(agent, chat: request)
            if !isGlobal(request) {
                tools.insert(.messageMergeAgent)
                tools.formUnion(envTools(for: agent))
            }
            return tools
        }
        if ownsChat, majorTaskChat(of: agent) != nil { return HandoffTool.majorTaskTools }
        var chatOwnerTools: Set<HandoffTool> = ownsChat ? HandoffTool.chatOwnerTools : []
        if ownsChat, agent.readOnly, agent.worktreePath == nil { chatOwnerTools.insert(.openWorktree) }
        var chatTools: Set<HandoffTool> = agent.taskId == nil ? [] : [.proposeRun, .draftSpec, .messageAgent, .askHuman]
        if ownsChat, agent.taskId != nil { chatTools.formUnion([.setChatStatus, .replySpec, .resolveRunHold, .postRepoRating]) }
        if ownsChat, let taskId = agent.taskId, let chat = (try? runtime.database.task(id: taskId)) ?? nil, chat.isOnboarding, !isGlobal(chat) { chatTools.insert(.proposeSetup) }
        let spawnedTools: Set<HandoffTool> = agent.spawnedById == nil ? [] : [.messageAgent, .askHuman, .submitResult]
        let requestTools = chatTools.union(chatOwnerTools).union(spawnedTools).union([.readChat]).union(envTools(for: agent))
        guard agent.runId != nil else { return requestTools }
        var tools: Set<HandoffTool> = requestTools.union([.askHuman, .createPin, .attachEvidence])
        if ownsChat { tools.formUnion([.submitPlan, .submitVerdict]) }
        if agent.readOnly { tools.insert(.submitVerdict) }
        if !agent.readOnly { tools.insert(.submitResult) }
        return tools
    }

    public func receive(_ message: HandoffMessage, from agentID: Int64) async throws -> String {
        guard let agent = try runtime.database.agent(id: agentID) else {
            throw HandoffError.notAllowed("This agent no longer exists.")
        }
        #if DEBUG
        runtime.debugTrace?.handoff(message, from: agent)
        #endif
        let reply = try await handle(message, from: agent, agentID: agentID)
        return runtime.projectRedactor(projectId: agent.projectId).redact(reply)
    }

    private func handle(_ message: HandoffMessage, from agent: Agent, agentID: Int64) async throws -> String {
        switch message {
        case .plan(let plan):
            let others = plan.tasks.filter { $0.agent != .builder }
            guard others.isEmpty else {
                throw HandoffError.notAllowed("Every plan task is built by a builder, and plan tasks run at the same time, so a checker couldn’t check them. Set agent to builder for: \(others.map(\.title).joined(separator: ", ")). The spec’s checkers review and test the work after the build.")
            }
            let (project, config) = try projectAndConfig(for: agent)
            try runtime.checkSkills(plan.tasks.flatMap(\.skills), in: project)
            let crewed = try crewModels(for: plan, agent: agent, config: config)
            plans[agentID] = (agent.runId, mergedPlan(crewed, runId: agent.runId))
            if let session = runtime.session(for: agent) {
                if let active = activePlanSteps[agentID] {
                    session.dropQueuedTurn(matching: active.prompt)
                    session.holdsQueuedTurns = true
                    heldPlanOwners[active.runId] = session
                } else if let runId = agent.runId {
                    session.holdsQueuedTurns = true
                    heldPlanOwners[runId] = session
                }
            }
            return Self.planReceipt(count: plan.tasks.count)
        case .verdict(let verdict):
            verdicts[agentID] = verdict
            return "Verdict “\(verdict.outcome)” recorded. End your turn now."
        case .result(let summary):
            results[agentID] = summary
            return "Result recorded. End your turn now."
        case .pin(let draft):
            guard let runId = agent.runId else { throw HandoffError.notAllowed("Pins belong to runs.") }
            let file = relativePath(draft.file, agent: agent)
            let now = Date()
            try await runtime.database.writer.write { db in
                var pin = Pin(
                    runId: runId, agentId: agentID, file: file, startLine: draft.startLine, endLine: draft.endLine,
                    title: draft.title, tags: draft.tags, explanation: draft.explanation, confidence: draft.confidence, category: draft.category,
                    createdAt: now, updatedAt: now
                )
                try pin.insert(db)
            }
            return "Pinned \(file):\(draft.startLine)-\(draft.endLine) for the user."
        case .evidence(let draft):
            guard let runId = agent.runId else { throw HandoffError.notAllowed("Evidence belongs to runs.") }
            return try await attachEvidence(draft, runId: runId, agent: agent)
        case .question(let question, let questions):
            if agent.runId != nil, [.builder, .checker].contains(agent.kind), StatusOnlyQuestion.matches(question, questions: questions) {
                return StatusOnlyQuestion.answer
            }
            escalatePilotHolds(from: agent, question: question, questions: questions)
            if let runId = agent.runId, try relayOwner(for: agent, runId: runId) != nil {
                awaitingOwner.insert(agentID)
                #if DEBUG
                runtime.debugTrace?.questionAsked(by: agent, routedTo: "owner", body: question, questions: questions)
                #endif
                let relayed = RelayedQuestion(
                    projectId: agent.projectId, runId: runId, agentId: agentID, agentName: displayName(of: agent), body: question, questions: questions
                )
                questionRelay.enqueue(relayed)
                if [.builder, .checker].contains(agent.kind) { remindOwnerLater(of: relayed) }
                return "Your question was sent to your Pilot, who will answer it or ask the user. End your turn now; the answer arrives as your next message."
            }
            if agent.runId == nil, let spawner = try spawner(of: agent), let session = runtime.session(for: spawner) {
                awaitingOwner.insert(agentID)
                #if DEBUG
                runtime.debugTrace?.questionAsked(by: agent, routedTo: "spawner", body: question, questions: questions)
                #endif
                session.send(QuestionRelay.spawnedAgentMessage(agentName: displayName(of: agent), body: question, questions: questions))
                return "Your question was sent to \(displayName(of: spawner)), who started you and will answer it or ask the user. End your turn now; the answer arrives as your next message."
            }
            _ = try runtime.database.createChatRequest(ChatRequest(
                projectId: agent.projectId, runId: agent.runId, agentId: agentID, kind: .question,
                title: "\(displayName(of: agent)) asks", body: question, questions: questions.isEmpty ? nil : questions, createdAt: .now
            ))
            #if DEBUG
            runtime.debugTrace?.questionAsked(by: agent, routedTo: "user", body: question, questions: questions)
            #endif
            return "Your question was sent to the user. End your turn now; the answer arrives as your next message."
        case .proposal(let proposal):
            guard let taskId = agent.taskId else { throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can propose runs.") }
            if try runtime.database.runs(taskId: taskId).contains(where: \.isActive) {
                throw HandoffError.notAllowed("A run for this request is still going. Use message_agent to change it, or wait until it ends.")
            }
            let posted = try runtime.database.insert(ChatMessage(
                projectId: agent.projectId, taskId: taskId, kind: .proposal, text: proposal.brief,
                title: proposal.title, status: .open, createdAt: .now
            ))
            if vibeTaskChat(of: agent) != nil { return try await autoStart(posted) }
            let attached = (try? specStore.draft(projectId: agent.projectId, taskId: taskId)).flatMap { $0 }.flatMap { $0.status == .done ? nil : $0 }
            let note = attached.map { " The spec draft “\($0.title)” is attached; starting the run commits it and makes its acceptance criteria the run’s." } ?? ""
            let previous = try runtime.database.previousRunAgents(taskId: taskId)
            let clearing = previous.isEmpty ? "" : " Starting it clears \(runtime.database.previousRunSummary(of: previous)) (\(previous.map { displayName(of: $0) }.joined(separator: ", "))). Tell the user in your reply."
            return "The user sees your proposal with a Start button.\(note)\(clearing) End your turn now. If they start it, you’ll be asked to plan it."
        case .agentMessage(let name, let text) where (try? ownsChat(agent)) == true:
            let target = try otherAgent(named: name, from: agent)
            let targetName = displayName(of: target)
            try requireActiveChecker(target)
            guard let session = runtime.session(for: target) else { throw HandoffError.notAllowed("\(targetName) can’t receive messages.") }
            let sender = agent.taskId == nil || target.spawnedById == agent.id
                ? "Message from \(displayName(of: agent)):"
                : "Message from \(displayName(of: agent)), passing on the user’s instruction:"
            #if DEBUG
            if awaitingOwner.contains(session.id) { runtime.debugTrace?.questionAnswered(for: target, answer: text, via: "owner") }
            #endif
            awaitingOwner.remove(session.id)
            session.send("\(sender)\n\n\(text)")
            return "Sent to \(targetName)."
        case .agentMessage(let name, let text) where agent.taskId == nil && agent.spawnedById != nil:
            guard let spawner = try spawner(of: agent), let session = runtime.session(for: spawner) else {
                throw HandoffError.notAllowed("The agent that started you no longer exists, so there’s no one to message.")
            }
            let spawnerName = displayName(of: spawner)
            let requested = name.trimmingCharacters(in: .whitespaces)
            guard [spawner.name, spawnerName].contains(where: { $0.caseInsensitiveCompare(requested) == .orderedSame }) else {
                throw HandoffError.notAllowed("You can only message \(spawnerName), the agent that started you.")
            }
            session.send("Message from \(displayName(of: agent)), an agent you started:\n\n\(text)")
            return "Sent to \(spawnerName)."
        case .agentMessage(let name, let text):
            guard let taskId = agent.taskId else { throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can message run agents.") }
            let activeRuns = Set(try runtime.database.runs(taskId: taskId).filter(\.isActive).compactMap(\.id))
            guard !activeRuns.isEmpty else { throw HandoffError.notAllowed("No run is going for this request, so there’s no one to message.") }
            let candidates = try runtime.database.agents(inProject: agent.projectId)
                .filter { $0.id != agentID && $0.archivedAt == nil && $0.runId.map(activeRuns.contains) == true }
            let target = try resolveAgent(named: name, among: candidates, config: try projectConfig(for: agent), missing: "No agent named “\(name)” in this request’s run.")
            try requireActiveChecker(target)
            guard let session = runtime.session(for: target) else {
                throw HandoffError.notAllowed("\(displayName(of: target)) can’t receive messages.")
            }
            #if DEBUG
            if awaitingOwner.contains(session.id) { runtime.debugTrace?.questionAnswered(for: target, answer: text, via: "owner") }
            #endif
            awaitingOwner.remove(session.id)
            session.send("Message from \(displayName(of: agent)), passing on the user’s instruction:\n\n\(text)")
            return "Sent to \(displayName(of: target))."
        case .listAgents:
            try requireChatOwner(agent)
            let agents = try runtime.database.agents(inProject: agent.projectId).filter { $0.archivedAt == nil && !$0.isHidden }
            let labels = distinctNames(of: agents, config: try projectConfig(for: agent))
            return zip(agents, labels).map { listing(of: $0, label: $1, isCaller: $0.id == agentID) }.joined(separator: "\n")
        case .spawnAgent(let request):
            try requireChatOwner(agent)
            let (project, config) = try projectAndConfig(for: agent)
            let resolved = try resolve(request, config: config)
            let model = try crewModel(resolved.model, for: agent)
            let spawned = try await runtime.spawn(
                in: project, kind: resolved.kind, count: request.count, git: try requireGit(for: project),
                name: resolved.name, model: model, task: resolved.instructions, skills: resolved.skills, spawnedBy: agent,
                permissionMode: resolved.permissionMode
            )
            let skills = resolved.skills.isEmpty ? "" : " with \(resolved.skills.joined(separator: ", "))"
            return "Started \(spawned.map { AgentNaming.displayName(of: $0.agent) }.joined(separator: ", "))\(skills). Each agent’s report arrives as your next message when it finishes its turn. End your turn now."
        case .stopAgent(let name):
            try requireChatOwner(agent)
            let target = try otherAgent(named: name, from: agent)
            guard let session = runtime.session(for: target) else { throw HandoffError.notAllowed("\(displayName(of: target)) can’t be stopped.") }
            session.stop()
            return "Stopping \(displayName(of: target))."
        case .deleteAgent(let name, let deleteBranch):
            try requireChatOwner(agent)
            let target = try otherAgent(named: name, from: agent)
            let targetName = displayName(of: target)
            if let runId = target.runId, try runtime.database.run(id: runId)?.isActive == true {
                throw HandoffError.notAllowed("\(targetName) is part of an active run. Stop it with stop_agent instead.")
            }
            let (project, _) = try projectAndConfig(for: agent)
            guard let session = runtime.session(for: target) else { throw HandoffError.notAllowed("\(targetName) can’t be deleted.") }
            try await runtime.delete(session, in: project, git: try requireGit(for: project), deleteBranch: deleteBranch)
            return "Deleted \(targetName)\(deleteBranch && target.branch != nil ? " and its branch" : "")."
        case .openWorktree:
            try requireChatOwner(agent)
            guard agent.worktreePath == nil else { throw HandoffError.notAllowed("You already work in \(agent.worktreePath ?? "a worktree").") }
            let (project, _) = try projectAndConfig(for: agent)
            guard let session = runtime.session(for: agent) else { throw HandoffError.notAllowed("This agent no longer exists.") }
            try await runtime.openWorktree(for: session, in: project, git: try requireGit(for: project))
            let path = session.agent.worktreePath ?? ""
            let branch = session.agent.branch.map { " on branch \($0)" } ?? ""
            session.send("Your worktree at \(path)\(branch) is ready and you can now edit files there. Continue with the change you were about to make.")
            return "Worktree ready at \(path)\(branch). End your turn now; your next turn runs there with write access."
        case .readChat(let request):
            return try await readChat(request)
        case .draftSpec(var request):
            if mainChat(of: agent)?.effectivePlanMode == .vibe { throw HandoffError.notAllowed(Self.draftInVibeMode) }
            if mainChat(of: agent) == nil { request.draftId = nil }
            let target = try specTarget(request.project, for: agent)
            let reply = try await postSpecDraft(try draftSpec(request, from: agent), draftId: request.draftId, target: target, from: agent)
            if let chat = vibeTaskChat(of: agent) { return try await autoApproveSpec(in: chat) }
            return reply
        case .setupProposal(let proposal):
            return try postSetupProposal(proposal, from: agent)
        case .repoRating(let draft):
            return try await postRepoRating(draft, from: agent)
        case .replySpec(let text, let draftId):
            return try await replySpec(text, draftId: draftId, from: agent)
        case .setChatStatus(let status, let reason):
            let reply = try setChatStatus(status, reason: reason, from: agent)
            if status.closeReason != nil, let taskId = agent.taskId { await specReviews?.endSpecReview(taskId: taskId) }
            return reply
        case .resolveRunHold(let runID, let action, let note):
            return try resolveRunHold(runID, action: action, note: note, from: agent)
        case .createTask(let draftId, let inline, let dependsOn):
            return try await createTask(fromDraft: draftId, inline: inline, dependsOn: dependsOn, from: agent)
        case .listTasks:
            return try await listTasks(from: agent)
        case .messageTask(let taskID, let message, let daemon):
            return try await messageTask(taskID, message: message, daemon: daemon, from: agent)
        case .listProjects:
            return try listProjects(from: agent)
        case .mergeQueue, .takeMergeConflict, .requeueMerge, .reorderMergeQueue, .holdMerge, .removeFromMergeQueue, .reportToCommander, .messageMergeAgent:
            return try await runMergeQueueTool(message, from: agent)
        case .manageProject(let action):
            return try manageProject(action, from: agent)
        case .appTool(let action):
            return try await runAppTool(action, from: agent)
        case .envTool(let action):
            return try runEnvTool(action, from: agent)
        }
    }

    func resolveRunHold(_ runID: Int64, action: HoldAction, note: String?, from agent: Agent) throws -> String {
        guard agent.ownsChat, let taskId = agent.taskId else {
            throw HandoffError.notAllowed("Only a chat’s Pilot can resolve its run holds.")
        }
        guard let engine, let run = try runtime.database.run(id: runID), run.taskId == taskId else {
            throw HandoffError.notAllowed("Run \(runID) isn’t a run of your chat.")
        }
        let hold = try runtime.database.engineState(runId: runID).hold
        do {
            try engine.resolvePilotHold(run, action: action, note: note)
        } catch let error as RunEngineError {
            throw HandoffError.notAllowed(error.localizedDescription)
        }
        let step = hold.map { " on \($0.message)" } ?? ""
        let text = "\(AgentNaming.displayName(of: agent)) chose \(action.rawValue)\(step)" + (note.map { " — \($0)" } ?? "")
        try runtime.database.insert(ChatMessage(projectId: agent.projectId, taskId: taskId, kind: .note, text: text, runId: runID, createdAt: .now))
        if hold?.reason == .gates {
            return action == .continue
                ? "Saturn accepted the gate findings and the run continues. End your turn now."
                : "Saturn sent the work back to the builders with the gate findings. End your turn now."
        }
        switch action {
        case .retry: return "Saturn is running the step again. End your turn now; Saturn tells you if it fails again."
        case .continue: return "Saturn allowed one more round. End your turn now; Saturn tells you if it stops again."
        case .fail: return "The run is stopped as failed. Tell the user why in your reply: what you tried and exactly what you need from them, if anything."
        }
    }

    private func escalatePilotHolds(from agent: Agent, question: String, questions: [HumanQuestion]) {
        guard agent.ownsChat, let taskId = agent.taskId, let engine else { return }
        let note = ([question] + questions.map(\.question)).joined(separator: "\n")
        for run in engine.pilotHeldRuns(taskId: taskId) {
            logged("escalating a held run") { try engine.escalateToUser(run, note: note) }
        }
    }

    private func resolve(_ request: AgentSpawnRequest, config: ProjectConfig) throws -> ResolvedAgent {
        var profile: AgentProfile?
        if let id = request.profile {
            guard let found = config.agentProfile(id) else {
                let ids = config.agents.map(\.id)
                throw HandoffError.notAllowed("Unknown agent profile “\(id)”. \(ids.isEmpty ? "This project has no agent profiles." : "Use one of: \(ids.joined(separator: ", ")).")")
            }
            profile = found
        } else if let kind = request.agent, config.replacedKinds.contains(kind) {
            let ids = config.profileIDs(of: kind).joined(separator: ", ")
            throw HandoffError.notAllowed("This project's agent profiles replace the plain \(kind.rawValue). Pass profile with one of: \(ids).")
        }
        guard let resolved = ResolvedAgent.resolve(
            profile: profile, kind: request.agent, model: request.model, instructions: request.task, skills: request.skills, name: request.name
        ) else { throw HandoffError.missing("agent") }
        return resolved
    }

    func postSetupProposal(_ proposal: SetupProposal, from agent: Agent) throws -> String {
        guard agent.ownsChat, let taskId = agent.taskId else { throw HandoffError.notAllowed("Only an onboarding chat’s Commander can propose the setup.") }
        let errors = proposal.validate(against: try projectConfig(for: agent))
        guard errors.isEmpty else {
            throw HandoffError.notAllowed("The setup has problems, so the user didn’t see it. Fix these and call \(HandoffTool.proposeSetup.rawValue) again:\n" + errors.map { "- \($0)" }.joined(separator: "\n"))
        }
        try runtime.database.insertSetupProposal(proposal, projectId: agent.projectId, taskId: taskId)
        return "The user sees your setup as a card listing every file Saturn will write, with Apply and Dismiss buttons. Nothing is written until they click Apply. End your turn now."
    }

    private func relayOwner(for agent: Agent, runId: Int64) throws -> Agent? {
        guard let run = try runtime.database.run(id: runId),
              let owner = try runtime.database.chatOwner(taskId: run.taskId), owner.id != agent.id, owner.taskId != nil,
              runtime.session(for: owner) != nil else { return nil }
        return runtime.database.pipeline(for: run).first(.plan) != nil ? owner : nil
    }

    public func runAgentStep(_ context: StepContext) async throws -> StepResult {
        let git = try requireGit(for: context.project)
        let config = ProjectConfigLoader.load(repository: context.project.filesRoot)
        let context = context.resolvingProfile(in: config)
        guard let kind = context.kind else { throw RunDriverError.missingAgent(context.step.id) }
        let expected = expectedHandoff(for: context.step, kind: kind)
        let isQAStep = !kind.editsCode && expected == .verdict && context.step.tests
        if isQAStep, config.testing?.isYolo == true {
            return try skipYoloQA(context)
        }
        try await ensureServer()
        let runId = try requireRunID(context.run)
        try await ensureSpecBranch(for: context.run, project: context.project, git: git)

        var qaWorktree: (path: URL, branch: String?)?
        if isQAStep {
            switch try await prepareIntegrationWorktree(for: context.run, project: context.project, git: git, purpose: "qa") {
            case .ready(let path, let branch):
                qaWorktree = (path, branch)
            case .conflict(let branch, let files):
                let verdict = Verdict(
                    outcome: StepOutcome.failed,
                    summary: "The branches don’t merge cleanly, so nothing was tested.",
                    issues: [ReviewIssue(description: "Merging \(branch) conflicts in \(files.joined(separator: ", ")). Rebase onto the other branches and resolve.", agent: agentName(forBranch: branch, runId: runId, projectId: context.project.id))]
                )
                return .verdict(verdict)
            }
        }

        let session = try await reportingSetupFailure(runId: runId, projectId: context.project.id) {
            try await stepAgent(
                for: kind, context: context, runId: runId, git: git, worktree: qaWorktree, expected: expected,
                permissionMode: config.agentProfile(context.step.profile)?.permissionMode
            )
        }
        let startCost = session.agent.costUSD
        let earlyPlan = expected == .plan && !context.isLoopBack && plans[session.id]?.runId == runId
        if !earlyPlan { clearHandoffs(session.id) }
        let resuming = context.isResuming && session.transcript.session != nil
        let isFreshRework = expected == .result && context.isLoopBack && !resuming && session.shouldResetForRework
        let earlierSummary = isFreshRework ? (results[session.id] ?? lastAssistantText(session)) : ""
        if expected == .verdict || isFreshRework, !resuming {
            session.startNewSession()
        }
        let message = resuming
            ? resumeMessage(expected: expected)
            : stepMessage(
                context: context, expected: expected, config: config,
                freshRework: isFreshRework, branch: session.agent.branch, baseBranch: session.agent.baseBranch, earlierSummary: earlierSummary
            )
        #if DEBUG
        if !earlyPlan {
            runtime.debugTrace?.assign(session.agent, toStep: context.step.id, runStepId: context.runStepID, runTitle: context.run.title, message: message)
        }
        #endif

        let sessionID = session.id
        var handedOffPlan = false
        if expected == .plan {
            activePlanSteps[sessionID] = (runId, message)
        }
        if kind == .checker {
            activeCheckers.insert(sessionID)
        }
        defer {
            activeCheckers.remove(sessionID)
            if expected == .plan {
                activePlanSteps.removeValue(forKey: sessionID)
                if !handedOffPlan { releaseHeldTurns(runId: runId) }
            }
        }
        try await withTaskCancellationHandler {
            if earlyPlan {
                try await follow(session, expected: .plan)
            } else {
                try await drive(session, message: message, expected: expected)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stopAgents([sessionID]) }
        }
        let cost = session.agent.costUSD - startCost

        switch expected {
        case .plan:
            guard let plan = plans.removeValue(forKey: session.id)?.plan else { throw RunDriverError.missingHandoff(agent: displayName(of: session.agent), tool: expected.tool.qualifiedName) }
            handedOffPlan = true
            return .plan(plan, costUSD: cost)
        case .verdict:
            guard let verdict = verdicts[session.id] else { throw RunDriverError.missingHandoff(agent: displayName(of: session.agent), tool: expected.tool.qualifiedName) }
            return .verdict(verdict, costUSD: cost)
        case .result:
            let heads = await branchHeads(of: [session], in: context.project, git: git)
            return .done(results[session.id] ?? lastAssistantText(session), branchHeads: heads, costUSD: cost)
        }
    }

    nonisolated static let yoloSkipSummary = "Skipped: testing is yolo"

    private func skipYoloQA(_ context: StepContext) throws -> StepResult {
        let outcome = StepOutcome.passed
        let text = "\(context.step.displayTitle): \(Self.yoloSkipSummary). .saturn/testing.yaml lists no expectations, so no QA agent ran."
        try runtime.database.insert(ChatMessage(projectId: context.run.projectId, taskId: context.run.taskId, kind: .note, text: text, runId: context.run.id, createdAt: .now))
        return .verdict(Verdict(outcome: outcome, summary: Self.yoloSkipSummary))
    }

    public func runSpawnStep(_ context: SpawnContext) async throws -> StepResult {
        let assignments = context.plan.tasks
        var context = context
        let config = ProjectConfigLoader.load(repository: context.step.project.filesRoot)
        context.step = context.step.resolvingProfile(in: config)
        try await ensureServer()
        let git = try requireGit(for: context.step.project)
        let runId = try requireRunID(context.step.run)
        defer { releaseHeldTurns(runId: runId) }
        let project = context.step.project
        try await ensureSpecBranch(for: context.step.run, project: project, git: git)

        let existing = try runtime.runSessions(runId: runId, projectId: project.id ?? -1).filter { !$0.agent.readOnly && $0.agent.planTaskId != nil }
        var builders: [(session: AgentSession, task: PlanTask)] = []
        for task in assignments {
            let key = task.id
            if let session = existing.first(where: { $0.agent.planTaskId == key }) {
                try await reportingSetupFailure(runId: runId, projectId: project.id) { try await runtime.repairSetup(of: session) }
                builders.append((session, task))
                continue
            }
            let session = try await reportingSetupFailure(runId: runId, projectId: project.id) {
                try await runtime.createRunAgent(
                    in: project, kind: .builder, model: task.model ?? context.step.step.model, skills: task.skills, runId: runId, runStepId: context.step.runStepID,
                    planTaskId: key, task: task.title, permissionMode: config.agentProfile(context.step.step.profile)?.permissionMode, git: git
                )
            }
            builders.append((session, task))
        }

        let feedback = context.feedback
        var conflictMessages: [Int64: String] = [:]
        if context.step.isLoopBack, let conflict = try await firstConflict(for: context.step.run, project: project, git: git),
           let session = builders.first(where: { $0.session.agent.branch == conflict.branch })?.session,
           let worktree = session.agent.worktreeURL {
            conflictMessages[session.id] = try await stageConflict(conflict, in: worktree, git: git)
        }
        let startCosts = Dictionary(uniqueKeysWithValues: builders.map { ($0.session.id, $0.session.agent.costUSD) })
        var active: [(AgentSession, String)] = []
        for (session, task) in builders {
            if let conflictMessage = conflictMessages[session.id] {
                if !context.step.isResuming && session.shouldResetForRework { session.startNewSession() }
                clearHandoffs(session.id)
                active.append((session, conflictMessage))
            } else if context.step.isLoopBack, let feedback {
                let issues = relevantIssues(feedback.issues, for: session, task: task)
                guard !issues.isEmpty || feedback.issues.allSatisfy({ $0.agent == nil && $0.file == nil }) else { continue }
                let fresh = !context.step.isResuming && session.shouldResetForRework
                let earlierSummary = fresh ? (results[session.id] ?? lastAssistantText(session)) : ""
                if fresh { session.startNewSession() }
                clearHandoffs(session.id)
                active.append((session, feedbackMessage(
                    feedback, issues: issues, task: task,
                    freshRework: fresh, branch: session.agent.branch, baseBranch: session.agent.baseBranch, earlierSummary: earlierSummary
                )))
            } else if context.step.isResuming, results[session.id] != nil {
                continue
            } else {
                clearHandoffs(session.id)
                active.append((session, buildMessage(task: task, context: context, testing: effectiveTesting(for: context.step.run, config: config))))
            }
        }

        let activeIDs = active.map(\.0.id)
        try await withTaskCancellationHandler {
            let starts = active.map { ($0.0, $0.0.completedTurns, $0.1) }
            for (session, _, message) in starts {
                #if DEBUG
                runtime.debugTrace?.assign(session.agent, toStep: context.step.step.id, runStepId: context.step.runStepID, runTitle: context.step.run.title, message: message)
                #endif
                session.send(message)
            }
            releaseHeldTurns(runId: runId)
            for (session, start, _) in starts {
                try await follow(session, expected: .result, afterTurn: start)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stopAgents(activeIDs) }
        }

        let taskResults = builders.map { session, task in
            TaskResult(planTaskId: session.agent.planTaskId ?? task.id, agentName: session.agent.name, summary: results[session.id] ?? lastAssistantText(session))
        }
        let cost = builders.reduce(0) { $0 + $1.session.agent.costUSD - (startCosts[$1.session.id] ?? 0) }
        let summary = taskResults.map { "\($0.agentName ?? "Agent"): \($0.summary)" }.joined(separator: "\n")
        let heads = await branchHeads(of: builders.map(\.session), in: project, git: git)
        return .done(summary, taskResults: taskResults, branchHeads: heads, costUSD: cost)
    }

    public func releaseHeldTurns(runId: Int64) {
        heldPlanOwners.removeValue(forKey: runId)?.releaseQueuedTurns()
    }

    func drive(_ session: AgentSession, message: String, expected: ExpectedHandoff) async throws {
        let start = session.completedTurns
        session.send(message)
        try await follow(session, expected: expected, afterTurn: start)
    }

    static let sessionEndTimeout: Duration = .seconds(5)

    func requireActiveChecker(_ target: Agent) throws {
        guard target.kind == .checker, target.runId != nil, let id = target.id, !activeCheckers.contains(id) else { return }
        throw HandoffError.notAllowed("\(displayName(of: target))’s step failed or is being retried, so it can’t take messages. Use `\(HandoffTool.resolveRunHold.qualifiedName)` to retry the step instead.")
    }

    func stopAgents(_ ids: [Int64]) {
        for id in ids {
            guard let agent = try? runtime.database.agent(id: id), let session = runtime.session(for: agent) else { continue }
            session.stop()
        }
    }

    func follow(_ session: AgentSession, expected: ExpectedHandoff, afterTurn initialTurn: Int? = nil) async throws {
        var nudged = false
        var start = initialTurn ?? session.completedTurns
        while true {
            try await waitForTurnEnd(session, afterTurn: start, expected: expected)
            if session.agent.status == .failed {
                throw RunDriverError.agentFailed(agent: displayName(of: session.agent), message: session.agent.lastError ?? "unknown error")
            }
            if hasHandoff(session.id, expected: expected) { return }
            if try hasOpenQuestion(session) {
                #if DEBUG
                let waitStart = Date()
                defer { traceRequestAnswer(for: session, since: waitStart) }
                #endif
                try await waitForAnswer(session)
                awaitingOwner.remove(session.id)
                start = session.completedTurns
                continue
            }
            if expected == .result, nudged || results[session.id] != nil { return }
            guard !nudged else {
                if expected == .verdict {
                    await runtime.end([session], timeout: Self.sessionEndTimeout)
                }
                throw RunDriverError.missingHandoff(agent: displayName(of: session.agent), tool: expected.tool.qualifiedName)
            }
            nudged = true
            start = session.completedTurns
            session.send("You ended your turn without calling `\(expected.tool.qualifiedName)`. Call it now with your \(expected == .plan ? "plan" : expected == .verdict ? "verdict" : "summary"), then end your turn.")
        }
    }

    private func waitForTurnEnd(_ session: AgentSession, afterTurn start: Int, expected: ExpectedHandoff) async throws {
        try await Task.sleep(for: pollInterval)
        while session.isRunning || session.isWaitingOnBackgroundWork || session.isQueued || session.agent.status == .working || session.agent.status == .waiting {
            if session.completedTurns > start, hasHandoff(session.id, expected: expected) { return }
            try Task.checkCancellation()
            try await Task.sleep(for: pollInterval)
        }
    }

    private func waitForAnswer(_ session: AgentSession) async throws {
        while try hasOpenQuestion(session), !session.isRunning, !session.isWaitingOnBackgroundWork, !session.isQueued {
            try Task.checkCancellation()
            try await Task.sleep(for: pollInterval)
        }
    }

    func hasOpenQuestion(_ session: AgentSession) throws -> Bool {
        if awaitingOwner.contains(session.id) { return true }
        return try runtime.database.openChatRequests(projectId: session.agent.projectId)
            .contains { $0.agentId == session.id && $0.kind == .question }
    }

    private func hasHandoff(_ agentID: Int64, expected: ExpectedHandoff) -> Bool {
        switch expected {
        case .plan: plans[agentID] != nil
        case .verdict: verdicts[agentID] != nil
        case .result: results[agentID] != nil
        }
    }

    func clearHandoffs(_ agentID: Int64) {
        plans[agentID] = nil
        verdicts[agentID] = nil
        results[agentID] = nil
    }

    private func stepAgent(
        for kind: AgentKind, context: StepContext, runId: Int64, git: GitClient, worktree: (path: URL, branch: String?)?, expected: ExpectedHandoff,
        permissionMode: PermissionMode? = nil
    ) async throws -> AgentSession {
        let sessions = try runtime.runSessions(runId: runId, projectId: context.project.id ?? -1)
        let approved = kind == .checker ? context.inputs.plan?.checkerModel(forStep: context.step.id) : nil
        let model = approved ?? context.step.model
        if let worktree {
            if let qa = sessions.first(where: { $0.agent.kind == kind && $0.agent.planTaskId == nil && $0.agent.worktreeURL.map(realPath(of:)) == realPath(of: worktree.path) }) {
                return qa
            }
            return try await runtime.createRunAgent(
                in: context.project, kind: kind, model: model, runId: runId, runStepId: context.runStepID, task: context.step.displayTitle,
                readOnlyWorktree: worktree, permissionMode: permissionMode, git: git
            )
        }
        let reusable = sessions.first { session in
            let agent = session.agent
            guard agent.kind == kind, agent.planTaskId == nil, expected != .verdict || agent.taskId == nil, approved == nil || agent.model == approved else { return false }
            switch kind {
            case .general, .commander, .pilot: return !agent.readOnly || agent.worktreePath == nil
            case .builder: return !agent.readOnly
            case .checker: return agent.readOnly && agent.worktreePath == nil
            case .merger: return false
            }
        }
        if let reusable {
            try await runtime.repairSetup(of: reusable)
            return reusable
        }
        return try await runtime.createRunAgent(
            in: context.project, kind: kind, model: model, runId: runId, runStepId: context.runStepID, task: context.inputs.taskTitle,
            permissionMode: permissionMode, git: git
        )
    }

    private func reportingSetupFailure<Value>(runId: Int64, projectId: Int64?, _ operation: () async throws -> Value) async throws -> Value {
        do {
            return try await operation()
        } catch let error as SetupScriptError {
            let failed = (try? runtime.runSessions(runId: runId, projectId: projectId ?? -1))?.last { runtime.setupFailed($0) }
            throw RunDriverError.setupFailed(agent: failed.map { displayName(of: $0.agent) } ?? "a new agent", message: error.localizedDescription)
        }
    }

    func expectedHandoff(for step: PipelineStep, kind: AgentKind) -> ExpectedHandoff {
        switch step.kind {
        case .plan: .plan
        case .check: .verdict
        case .build, .checks, .gates, .approve, .merge: kind.editsCode ? .result : .verdict
        }
    }
}
