import Foundation

public struct PlanTask: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var details: String
    public var agent: AgentKind
    public var skills: [String]
    public var files: [String]
    public var model: String?
    public var modelReason: String?

    public init(
        id: String = UUID().uuidString, title: String, details: String = "", agent: AgentKind = .builder, skills: [String] = [], files: [String] = [],
        model: String? = nil, modelReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.details = details
        self.agent = agent
        self.skills = skills
        self.files = files
        self.model = model
        self.modelReason = modelReason
    }

    enum CodingKeys: String, CodingKey {
        case id, title, details, agent, role, skills, files, model
        case modelReason = "model_reason"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.title = try container.decode(String.self, forKey: .title)
        self.details = try container.decodeIfPresent(String.self, forKey: .details) ?? ""
        let named = try container.decodeIfPresent(String.self, forKey: .agent) ?? container.decodeIfPresent(String.self, forKey: .role)
        self.agent = named.map(AgentKind.guessing(roleID:)) ?? .builder
        self.skills = try container.decodeIfPresent([String].self, forKey: .skills) ?? []
        self.files = try container.decodeIfPresent([String].self, forKey: .files) ?? []
        self.model = (try? container.decodeIfPresent(String.self, forKey: .model))?.nilIfBlank
        self.modelReason = (try? container.decodeIfPresent(String.self, forKey: .modelReason))?.nilIfBlank
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(details, forKey: .details)
        try container.encode(agent, forKey: .agent)
        try container.encode(skills, forKey: .skills)
        try container.encode(files, forKey: .files)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(modelReason, forKey: .modelReason)
    }

    public var label: String {
        skills.isEmpty ? agent.rawValue : "\(agent.rawValue), skills: \(skills.joined(separator: ", "))"
    }
}

public struct PlanSpec: Sendable, Hashable, Codable {
    public var interfaces: [String]
    public var outOfScope: [String]
    public var acceptanceCriteria: [String]
    public var verification: String

    public init(interfaces: [String] = [], outOfScope: [String] = [], acceptanceCriteria: [String] = [], verification: String = "") {
        self.interfaces = interfaces
        self.outOfScope = outOfScope
        self.acceptanceCriteria = acceptanceCriteria
        self.verification = verification
    }

    enum CodingKeys: String, CodingKey {
        case interfaces, verification
        case outOfScope = "out_of_scope"
        case acceptanceCriteria = "acceptance_criteria"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.interfaces = try container.decodeIfPresent([String].self, forKey: .interfaces) ?? []
        self.outOfScope = try container.decodeIfPresent([String].self, forKey: .outOfScope) ?? []
        self.acceptanceCriteria = try container.decodeIfPresent([String].self, forKey: .acceptanceCriteria) ?? []
        self.verification = try container.decodeIfPresent(String.self, forKey: .verification) ?? ""
    }

    public var isEmpty: Bool {
        interfaces.isEmpty && outOfScope.isEmpty && acceptanceCriteria.isEmpty && verification.isEmpty
    }

    public var markdown: String {
        var parts: [String] = []
        if !interfaces.isEmpty { parts.append("Interfaces:\n" + interfaces.map { "- \($0)" }.joined(separator: "\n")) }
        if !acceptanceCriteria.isEmpty { parts.append("Acceptance criteria:\n" + acceptanceCriteria.map { "- \($0)" }.joined(separator: "\n")) }
        if !outOfScope.isEmpty { parts.append("Out of scope:\n" + outOfScope.map { "- \($0)" }.joined(separator: "\n")) }
        if !verification.isEmpty { parts.append("Verification: \(verification)") }
        return parts.joined(separator: "\n\n")
    }
}

public struct PlanChecker: Sendable, Hashable, Codable, Identifiable {
    public var step: String
    public var model: String?
    public var modelReason: String?

    public var id: String { step }

    public init(step: String, model: String?, modelReason: String? = nil) {
        self.step = step
        self.model = model
        self.modelReason = modelReason
    }

    enum CodingKeys: String, CodingKey {
        case step, model
        case modelReason = "model_reason"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.step = try container.decode(String.self, forKey: .step)
        self.model = (try? container.decodeIfPresent(String.self, forKey: .model))?.nilIfBlank
        self.modelReason = (try? container.decodeIfPresent(String.self, forKey: .modelReason))?.nilIfBlank
    }
}

public struct Plan: Sendable, Hashable, Codable {
    public var summary: String
    public var tasks: [PlanTask]
    public var spec: PlanSpec?
    public var checkers: [PlanChecker]

    public init(summary: String, tasks: [PlanTask], spec: PlanSpec? = nil, checkers: [PlanChecker] = []) {
        self.summary = summary
        self.tasks = tasks
        self.spec = spec
        self.checkers = checkers
    }

    enum CodingKeys: String, CodingKey {
        case summary, tasks, spec, checkers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.summary = try container.decode(String.self, forKey: .summary)
        self.tasks = try container.decode([PlanTask].self, forKey: .tasks)
        self.spec = try container.decodeIfPresent(PlanSpec.self, forKey: .spec).flatMap { $0.isEmpty ? nil : $0 }
        self.checkers = (try? container.decodeIfPresent([PlanChecker].self, forKey: .checkers)) ?? []
    }

    public func checkerModel(forStep step: String) -> String? {
        checkers.first { $0.step == step }?.model
    }
}

public struct ReviewIssue: Sendable, Hashable, Codable {
    public var description: String
    public var file: String?
    public var agent: String?

    public init(description: String, file: String? = nil, agent: String? = nil) {
        self.description = description
        self.file = file
        self.agent = agent
    }
}

public struct CriterionResult: Sendable, Hashable, Codable {
    public enum Status: String, Sendable, Hashable, Codable, CaseIterable {
        case pass
        case fail
        case notVerified = "not_verified"

        public init(lenient text: String) {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_") {
            case "pass", "passed", "passes", "ok", "met", "true", "yes": self = .pass
            case "fail", "failed", "fails", "not_met", "false", "no": self = .fail
            default: self = .notVerified
            }
        }
    }

    public var criterion: String
    public var status: Status
    public var evidence: String

    public init(criterion: String, status: Status, evidence: String = "") {
        self.criterion = criterion
        self.status = status
        self.evidence = evidence
    }

    enum CodingKeys: String, CodingKey {
        case criterion, status, evidence
    }

    init?(lenient value: JSONValue) {
        let criterion = value["criterion"]?.string ?? value["criterion"]?.int.map(String.init)
        guard let criterion = criterion?.trimmingCharacters(in: .whitespacesAndNewlines), !criterion.isEmpty else { return nil }
        self.criterion = criterion
        self.status = Status(lenient: value["status"]?.string ?? "")
        self.evidence = value["evidence"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

public struct Verdict: Sendable, Hashable, Codable {
    public var outcome: String
    public var summary: String
    public var issues: [ReviewIssue]
    public var criteria: [CriterionResult]

    public init(outcome: String, summary: String, issues: [ReviewIssue] = [], criteria: [CriterionResult] = []) {
        self.outcome = outcome
        self.summary = summary
        self.issues = issues
        self.criteria = criteria
    }

    enum CodingKeys: String, CodingKey {
        case outcome, summary, issues, criteria
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.outcome = try container.decode(String.self, forKey: .outcome)
        self.summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.issues = try container.decodeIfPresent([ReviewIssue].self, forKey: .issues) ?? []
        let criteria = (try? container.decodeIfPresent(JSONValue.self, forKey: .criteria))?.array ?? []
        self.criteria = criteria.compactMap(CriterionResult.init(lenient:))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(outcome, forKey: .outcome)
        try container.encode(summary, forKey: .summary)
        try container.encode(issues, forKey: .issues)
        if !criteria.isEmpty { try container.encode(criteria, forKey: .criteria) }
    }
}

public struct SpecDraftRequest: Sendable, Hashable, Codable {
    public var title: String
    public var owner: String?
    public var summary: String
    public var brief: String
    public var interfaces: [String]
    public var outOfScope: [String]
    public var acceptanceCriteria: [String]
    public var verification: String
    public var workers: [SpecWorker]
    public var workflow: String?
    public var draftId: String?
    public var project: String?

    public init(
        title: String, owner: String? = nil, summary: String = "", brief: String = "", interfaces: [String] = [], outOfScope: [String] = [],
        acceptanceCriteria: [String] = [], verification: String = "", workers: [SpecWorker] = [], workflow: String? = nil, draftId: String? = nil,
        project: String? = nil
    ) {
        self.draftId = SpecKey.normalized(draftId)
        self.brief = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        self.project = project?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.workers = workers
        self.workflow = workflow?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.title = title
        self.owner = owner
        self.summary = summary
        self.interfaces = interfaces
        self.outOfScope = outOfScope
        self.acceptanceCriteria = acceptanceCriteria
        self.verification = verification
    }

    enum CodingKeys: String, CodingKey {
        case title, owner, summary, brief, interfaces, verification, workers, workflow, project
        case outOfScope = "out_of_scope"
        case acceptanceCriteria = "acceptance_criteria"
        case draftId = "draft_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.draftId = SpecKey.normalized(try container.decodeIfPresent(String.self, forKey: .draftId))
        func clean(_ items: [String]?) -> [String] {
            (items ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        self.title = try container.decode(String.self, forKey: .title).trimmingCharacters(in: .whitespacesAndNewlines)
        self.owner = try container.decodeIfPresent(String.self, forKey: .owner)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.summary = try container.decodeIfPresent(String.self, forKey: .summary)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.brief = try container.decodeIfPresent(String.self, forKey: .brief)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.interfaces = clean(try container.decodeIfPresent([String].self, forKey: .interfaces))
        self.outOfScope = clean(try container.decodeIfPresent([String].self, forKey: .outOfScope))
        self.acceptanceCriteria = clean(try container.decodeIfPresent([String].self, forKey: .acceptanceCriteria))
        self.verification = try container.decodeIfPresent(String.self, forKey: .verification)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.workers = (try container.decodeIfPresent([SpecWorker].self, forKey: .workers) ?? []).filter { !$0.name.isEmpty }
        self.workflow = try container.decodeIfPresent(String.self, forKey: .workflow)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.project = try Self.projectReference(in: container)
    }

    static func projectReference(in container: KeyedDecodingContainer<CodingKeys>) throws -> String? {
        if let id = try? container.decodeIfPresent(Int64.self, forKey: .project) { return String(id) }
        return try container.decodeIfPresent(String.self, forKey: .project)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

public struct PinDraft: Sendable, Hashable, Codable {
    public var file: String
    public var startLine: Int
    public var endLine: Int
    public var title: String
    public var tags: [String]
    public var explanation: String
    public var confidence: Double?
    public var category: String?

    public init(file: String, startLine: Int, endLine: Int, title: String, tags: [String] = [], explanation: String, confidence: Double? = nil, category: String? = nil) {
        self.file = file
        self.startLine = startLine
        self.endLine = endLine
        self.title = title
        self.tags = tags
        self.explanation = explanation
        self.confidence = confidence
        self.category = category
    }

    enum CodingKeys: String, CodingKey {
        case file, title, tags, explanation, confidence, category
        case startLine = "start_line"
        case endLine = "end_line"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.file = try container.decode(String.self, forKey: .file)
        self.startLine = try container.decode(Int.self, forKey: .startLine)
        self.endLine = try container.decodeIfPresent(Int.self, forKey: .endLine) ?? startLine
        self.title = try container.decode(String.self, forKey: .title)
        self.tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.explanation = try container.decodeIfPresent(String.self, forKey: .explanation) ?? ""
        self.confidence = try container.decodeIfPresent(Double.self, forKey: .confidence).map { min(1, max(0, $0)) }
        self.category = try container.decodeIfPresent(String.self, forKey: .category)?.lowercased()
    }
}

public struct EvidenceDraft: Sendable, Hashable, Codable {
    public var kind: EvidenceKind
    public var file: String
    public var title: String
    public var note: String

    public init(kind: EvidenceKind, file: String, title: String, note: String = "") {
        self.kind = kind
        self.file = file
        self.title = title
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case kind, file, title, note
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try container.decode(EvidenceKind.self, forKey: .kind)
        self.file = try container.decode(String.self, forKey: .file)
        self.title = try container.decode(String.self, forKey: .title)
        self.note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

public struct HumanQuestion: Sendable, Hashable, Codable {
    public var question: String
    public var options: [String]

    public init(question: String, options: [String] = []) {
        self.question = question
        self.options = options
    }

    enum CodingKeys: String, CodingKey {
        case question, options
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.question = try container.decode(String.self, forKey: .question)
        self.options = try container.decodeIfPresent([String].self, forKey: .options) ?? []
    }
}

public enum HandoffMessage: Sendable, Hashable {
    case plan(Plan)
    case verdict(Verdict)
    case pin(PinDraft)
    case evidence(EvidenceDraft)
    case question(String, [HumanQuestion] = [])
    case result(String)
    case proposal(RunProposal)
    case agentMessage(agent: String, message: String)
    case listAgents
    case spawnAgent(AgentSpawnRequest)
    case stopAgent(String)
    case deleteAgent(String, deleteBranch: Bool)
    case openWorktree
    case readChat(ChatReadRequest)
    case draftSpec(SpecDraftRequest)
    case setupProposal(SetupProposal)
    case repoRating(RepoRatingDraft)
    case replySpec(String, draftId: String? = nil)
    case setChatStatus(ChatStatusTarget, reason: String?)
    case resolveRunHold(runID: Int64, action: HoldAction, note: String?)
    case createTask(draftId: String?)
    case listTasks
    case messageTask(taskID: Int64, message: String, daemon: DaemonID? = nil)
    case listProjects
    case mergeQueue
    case takeMergeConflict(taskID: Int64)
    case requeueMerge(taskID: Int64, summary: String, checks: [String])
    case reorderMergeQueue(taskIDs: [Int64])
    case holdMerge(taskID: Int64, untilTaskID: Int64?)
    case removeFromMergeQueue(taskID: Int64)
    case reportToCommander(MergeReport)
    case messageMergeAgent(String)
}

public struct MergeReport: Sendable, Hashable {
    public var summary: String
    public var needsUser: Bool
    public var question: String?

    public init(summary: String, needsUser: Bool = false, question: String? = nil) {
        self.summary = summary
        self.needsUser = needsUser
        self.question = question
    }
}

public enum ChatStatusTarget: String, Sendable, Hashable, CaseIterable {
    case open
    case finished
    case resolved
    case closed

    public var title: String {
        switch self {
        case .open: "Open"
        case .finished: "Finished"
        case .resolved: "Resolved"
        case .closed: "Closed"
        }
    }

    public var closeReason: RequestCloseReason? {
        switch self {
        case .resolved: .done
        case .closed: .dropped
        case .open, .finished: nil
        }
    }
}

public struct ChatReadRequest: Sendable, Hashable, Codable {
    public enum Section: String, Sendable, Hashable, CaseIterable, Codable {
        case overview
        case messages
        case run
        case transcript
    }

    public var requestID: Int64
    public var messageID: Int64?
    public var section: Section
    public var runID: Int64?
    public var agent: String?
    public var offset: Int?
    public var limit: Int?
    public var daemon: DaemonID?

    public init(
        requestID: Int64, messageID: Int64? = nil, section: Section = .overview, runID: Int64? = nil,
        agent: String? = nil, offset: Int? = nil, limit: Int? = nil, daemon: DaemonID? = nil
    ) {
        self.daemon = daemon
        self.requestID = requestID
        self.messageID = messageID
        self.section = section
        self.runID = runID
        self.agent = agent
        self.offset = offset
        self.limit = limit
    }
}

public struct AgentSpawnRequest: Sendable, Hashable, Codable {
    public var agent: AgentKind?
    public var profile: String?
    public var task: String
    public var name: String?
    public var model: String?
    public var count: Int
    public var skills: [String]

    public init(agent: AgentKind? = nil, profile: String? = nil, task: String, name: String? = nil, model: String? = nil, count: Int = 1, skills: [String] = []) {
        self.agent = agent
        self.profile = profile
        self.task = task
        self.name = name
        self.model = model
        self.count = count
        self.skills = skills
    }

    enum CodingKeys: String, CodingKey {
        case agent, profile, task, name, model, count, skills
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.profile = try container.decodeIfPresent(String.self, forKey: .profile)?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        if let named = try container.decodeIfPresent(String.self, forKey: .agent)?.trimmingCharacters(in: .whitespaces).lowercased().nilIfEmpty {
            guard let agent = AgentKind(rawValue: named), AgentKind.spawnable.contains(agent) else {
                throw HandoffError.notAllowed("Unknown agent “\(named)”. Use one of: \(AgentKind.spawnable.map(\.rawValue).joined(separator: ", ")), or pass an agent profile id as profile.")
            }
            self.agent = agent
        }
        guard agent != nil || profile != nil else { throw HandoffError.missing("agent") }
        self.task = try container.decode(String.self, forKey: .task)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
        self.count = max(1, try container.decodeIfPresent(Int.self, forKey: .count) ?? 1)
        self.skills = (try container.decodeIfPresent([String].self, forKey: .skills) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

public enum HandoffTool: String, Sendable, CaseIterable {
    public static let specCardRule = "The spec card shows the user the brief and quick view, so don't summarise the spec in the chat. End your turn now; put any decision you still need into ask_human."

    case submitPlan = "submit_plan"
    case submitVerdict = "submit_verdict"
    case submitResult = "submit_result"
    case createPin = "create_pin"
    case attachEvidence = "attach_evidence"
    case askHuman = "ask_human"
    case proposeRun = "propose_run"
    case messageAgent = "message_agent"
    case listAgents = "list_agents"
    case spawnAgent = "spawn_agent"
    case stopAgent = "stop_agent"
    case deleteAgent = "delete_agent"
    case openWorktree = "open_worktree"
    case readChat = "read_chat"
    case draftSpec = "draft_spec"
    case replySpec = "reply_spec"
    case setChatStatus = "set_chat_status"
    case proposeSetup = "propose_setup"
    case resolveRunHold = "resolve_run_hold"
    case postRepoRating = "post_repo_rating"
    case createTask = "create_task"
    case listTasks = "list_tasks"
    case messageTask = "message_task"
    case listProjects = "list_projects"
    case mergeQueue = "merge_queue"
    case takeMergeConflict = "take_merge_conflict"
    case requeueMerge = "requeue_merge"
    case reorderMergeQueue = "reorder_merge_queue"
    case holdMerge = "hold_merge"
    case removeFromMergeQueue = "remove_from_merge_queue"
    case reportToCommander = "report_to_commander"
    case messageMergeAgent = "message_merge_agent"

    public static let mergeQueueTools: Set<HandoffTool> = [.mergeQueue, .reorderMergeQueue, .holdMerge, .removeFromMergeQueue]

    public static let mergerTools: Set<HandoffTool> = [.mergeQueue, .takeMergeConflict, .requeueMerge, .removeFromMergeQueue, .reportToCommander, .readChat]

    public static let chatOwnerTools: Set<HandoffTool> = [.messageAgent, .listAgents, .spawnAgent, .stopAgent, .deleteAgent]

    public static let serverName = "saturn"

    public var qualifiedName: String { "mcp__\(Self.serverName)__\(rawValue)" }

    public var description: String {
        switch self {
        case .submitPlan:
            "Submit your plan: a short summary, the list of tasks with the files each owns and the installed skills its builder should load, and a short spec (interfaces, acceptance criteria, out of scope, verification). Skip the spec only when the request fits in one sentence. With an approved spec, leave model out: Saturn fills in each builder's and checker step's model from the spec and rejects a model it didn't approve, or a plan with more builders than it lists. In a task chat without a spec, give every task a model and a one-line model_reason, and list each workflow checker step (such as review or qa) in checkers with its model and reason. \(PlanModels.rule) Call once when planning is done, then end your turn."
        case .submitVerdict:
            "Submit your review or test verdict. outcome is approved or changes_requested for reviews, passed or failed for tests. List concrete issues. Then end your turn."
        case .submitResult:
            "Summarize what you built and how you verified it. Call when your task is finished, then end your turn."
        case .createPin:
            "Flag lines a human must read before this work ships: risky logic, security, migrations, money, data loss. Lines refer to the file in your worktree. Reviewers: give your confidence that it’s a real problem and a category; only pin what is worth a person’s time."
        case .attachEvidence:
            "Attach evidence for the user to see with your change: a screenshot or recording of UI you changed, or benchmark output for performance work. The file must be in your worktree or a folder you can read; Saturn keeps a copy."
        case .proposeRun:
            "Propose a workflow run for this request. If the workflow has no planning step, Saturn starts the run right away. Otherwise the user sees it with a Start button; nothing runs until they click it, and if they start it, you plan it. Give the workflow id, a short title and a brief with everything the planner needs from this conversation. Then end your turn."
        case .messageAgent:
            "Send an instruction to another agent in this project, by its name. It arrives as that agent's next message. Use it to pass on the user's instructions or to steer the crew you started. An agent a Commander or Pilot started can message only that agent."
        case .listAgents:
            "List every agent in this project with its kind, skills, status, branch, worktree and task."
        case .spawnAgent:
            "Start new agents with a task: builders get their own worktree and branch and edit code; checkers are read-only and start fresh, for reviews and tests. Pass profile to start one of the project's agent profiles: it fills in the kind, model, skills and instructions, and any argument you also pass overrides it. Choose the installed skills each should load. Before calling it, propose how many agents to start with a one-line reason for each and get the user's explicit yes in chat; never start more than they confirmed. They start working on the task right away. When each one ends its turn, its report arrives as your next message, so end your turn after calling this instead of checking on them."
        case .stopAgent:
            "Stop another agent's current turn and drop its queued messages. It keeps its worktree, branch and history and can be messaged again later."
        case .deleteAgent:
            "Delete another agent: stop it, remove its worktree and history, and delete its branch when delete_branch is true. Agents in a running workflow can't be deleted; stop them instead."
        case .openWorktree:
            "Get your own git worktree and branch so you can change code yourself. Call it only when you must edit files, then end your turn; your next turn runs inside the worktree with write access."
        case .askHuman:
            "Ask the user questions you can't answer from the code or docs. Put shared context in question. When you need several decisions, list each one in questions, with options when there are clear choices; the user answers them one at a time. After calling it, end your turn; the answers arrive as your next message, numbered like your questions."
        case .readChat:
            "Read a Saturn request chat from any project: its messages, runs, run step history and agent transcripts. A link saturn://chat/<request_id>?message=<message_id> maps to request_id and message_id, and its ?daemon=<uuid> maps to daemon; call this tool whenever a message contains such a link. Start with the overview section, then page with offset and limit or pull the messages, run or transcript section."
        case .draftSpec:
            "Create or replace this request’s spec draft: a summary, a brief of one or two plain sentences for the spec card’s quick view, interfaces, out of scope, checkable acceptance criteria, how to verify the whole change, the workflow the run will use, and every worker the run will need (builders you will start and the checkers its review and QA steps run), in start order, each with a one-line reason, its skills, and its model with a one-line model_reason. Builders and checkers take a model from your provider's crew pair: \(PlanModels.rule) You propose the agent count; the user confirms it by approving the spec. Split builders across distinct areas (such as engine/backend, macOS app, and web client) whenever tasks own distinct files — even when they share a protocol — by freezing the exact command names, arguments, and JSON shapes in `interfaces` so each builder tests against that contract, and assign the cheaper model to UI/client tasks. Saturn renders it as a review page the user annotates in Lavish, with the workflow, the worker table, the total agent count and an Approve & start button; their notes arrive as chat messages tagged as spec feedback. Send the complete spec each time. Draft a spec before proposing a run for any non-trivial request; starting the run commits it. Approving the spec is the user’s go-ahead for the plan, the workflow and the agent count: once approved, don’t ask again for approval of the plan or how many agents to start. Approving the spec also approves each worker's model. Saturn rejects a plan that needs more builders or a new role than the spec lists. \(HandoffTool.specCardRule)"
        case .replySpec:
            "Answer the user on this request’s spec review page in Lavish, after you handled their spec feedback. The reply shows in the page’s conversation panel and marks the notes you received as done. Keep it short."
        case .proposeSetup:
            "Propose this project's Saturn setup at the end of onboarding: the mission (markdown), where specs live (spec or .saturn/specs), the agent profiles (exactly one builder, with the id developer, plus checkers such as review and QA), a custom workflow that uses them and builds with developer (same shape as a .saturn/workflows YAML file, plus its id), whether it becomes the default, the Commands, Stack, Purpose and Testing sections for AGENTS.md plus optional Conventions and Gotchas (agents_md), nested AGENTS.md files with each area's rules (area_docs), and the agreed testing expectations (testing, written to .saturn/testing.yaml; an empty list means yolo). Saturn merges those sections into the existing AGENTS.md and keeps everything else in it. Saturn checks it and returns any problems for you to fix. A valid setup shows the user a card listing every file Saturn will write; nothing is written until they click Apply. Then end your turn."
        case .setChatStatus:
            "Set this task’s status. finished: the work is done and waits on the user; agents, worktrees and branches stay. resolved: the user confirmed the goal is met. closed: the user abandoned it. Resolving or closing deletes the task’s agents, worktrees and branches after your turn ends. open: work resumes. Only open works while a run is going."
        case .postRepoRating:
            "Post this repo's agent-readiness rating as a card in the chat, at the end of the rate-repo skill. Give points for all six rubric categories (\(RepoRubric.categories.map { "\($0.id) 0–\($0.max)" }.joined(separator: ", "))), the fixes that would raise the score (each with a prompt a fresh Commander chat can act on alone, and points no higher than its category is missing), a markdown report and a one-line summary. Saturn checks it, fills in the branch, commit and duration, stores it and returns any problems for you to fix. Then end your turn."
        case .createTask:
            "Create a task from an approved spec draft in this Commander chat. Pass the draft_id you gave draft_spec (leave it out for the draft without one). Saturn refuses drafts the user hasn't approved. The task gets its own Pilot chat seeded with the spec and brief, and its run starts on the spec's workflow without another approval. The task reports back here when it finishes, needs the user or fails. Then end your turn."
        case .listTasks:
            "List the tasks this Commander chat created, with each task's id, title, status, stage, current run step and cost. Tasks on SSH hosts show their host and daemon id."
        case .listProjects:
            "List the open projects you can create tasks in, with each project's id, name, path and host. Projects on connected SSH hosts carry their host. Pass a project's name or id as `project` to draft_spec, or name@host for a project on an SSH host."
        case .messageTask:
            "Send a message to the Pilot of one of this Commander chat's tasks, by its task id from list_tasks (and its daemon id when the task runs on an SSH host). It arrives as that Pilot's next message."
        case .mergeQueue:
            "List the merge queue: the approved tasks waiting to merge into their project's base branch, in order, with each one's state (queued, merging, conflict, resolving, held, failed), conflict files, hold and error."
        case .takeMergeConflict:
            "Take a task whose merge conflicted. Saturn gives you a worktree on the task's delivery branch with the latest base merged in and the conflict markers left in, and returns its path and the conflicting files. Resolve them there, run the touched suites and builds, commit, then call requeue_merge."
        case .requeueMerge:
            "Put a task back in the merge queue at its old place after you resolved its conflict and committed, or after the user fixed a blocked checkout. Saturn checks the branch has no conflict markers or unmerged paths and contains the latest base. Give a short summary of the resolution and the commands you ran."
        case .reorderMergeQueue:
            "Change the merge queue order of a project. List task ids in the order they should merge; tasks you leave out keep their relative order after them."
        case .reportToCommander:
            "Report to the project's Commander after each conflict you resolve or can't: one or two lines on what you resolved and the checks you ran, or why you're blocked. Saturn posts it as a note in the Commander chat and wakes the Commander. Set needs_user and give one question only when the user must decide (incompatible product choices) or fix the main checkout; the Commander asks them and relays the answer to you. Then end your turn."
        case .messageMergeAgent:
            "Send a message to this project's hidden merge agent, such as the user's answer to the question in its merge report. It arrives as the merge agent's next message."
        case .holdMerge:
            "Hold a queued task until another task merges, for example one that builds on it; it then merges right after that task. Leave until_task_id out to release the hold."
        case .removeFromMergeQueue:
            "Remove a task from the merge queue when the user rules it out. Saturn cancels its run, cleans up its worktrees and keeps its delivery branch, releases tasks held until it, and starts the next merge. A task that is merging right now can't be removed."
        case .resolveRunHold:
            "Resolve a run hold Saturn sent you: a failed, timed-out or looping step of this chat’s run. Fix the problem first, then pick retry (run the failed step again), continue (allow one more loop round) or fail (stop the run). These do exactly what the user’s Retry, Continue once and Fail buttons do."
        }
    }

    public var inputSchema: JSONValue {
        func string(_ description: String) -> JSONValue { .object(["type": .string("string"), "description": .string(description)]) }
        let taskID: JSONValue = .object(["type": .string("integer"), "description": .string("The task id from merge_queue")])
        func array(_ items: JSONValue) -> JSONValue { .object(["type": .string("array"), "items": items]) }
        func object(_ properties: [String: JSONValue], required: [String]) -> JSONValue {
            .object(["type": .string("object"), "properties": .object(properties), "required": .array(required.map(JSONValue.string))])
        }
        switch self {
        case .submitPlan:
            return object([
                "summary": string("One paragraph describing the approach"),
                "tasks": array(object([
                    "title": string("Short imperative task title"),
                    "details": string("What to build, constraints, and how to verify it"),
                    "agent": .object([
                        "type": .string("string"), "enum": .array([.string(AgentKind.builder.rawValue)]),
                        "description": .string("Who builds this task: always builder. Reviews and tests run in the workflow's own steps after the build."),
                    ]),
                    "skills": array(string("An installed skill the builder should load for this task")),
                    "files": array(string("A file or folder this task owns")),
                    "model": string("The builder’s model, from your task’s crew pair: opus or sonnet on Claude, agy:gemini-4-neon-medium or agy:gemini-4-carbon-medium on Antigravity. Leave it out with an approved spec: Saturn fills in the approved model. Required in a task chat without a spec."),
                    "model_reason": string("One line on why this model fits the task"),
                ], required: ["title"])),
                "checkers": array(object([
                    "step": string("The workflow step id that runs the checker, such as review or qa"),
                    "model": string("The checker’s model, from the same crew pair as the builders. Leave it out with an approved spec"),
                    "model_reason": string("One line on why this model fits the check"),
                ], required: ["step"])),
                "spec": object([
                    "interfaces": array(string("A function, endpoint, type or command the work adds or changes, with its signature")),
                    "acceptance_criteria": array(string("A checkable statement that is true when the work is done")),
                    "out_of_scope": array(string("Something this work deliberately doesn't do")),
                    "verification": string("How to verify the whole change end to end"),
                ], required: []),
            ], required: ["summary", "tasks"])
        case .submitVerdict:
            return object([
                "outcome": .object(["type": .string("string"), "enum": .array(["approved", "changes_requested", "passed", "failed"].map(JSONValue.string))]),
                "summary": string("What you checked and what you found"),
                "issues": array(object([
                    "description": string("The problem and the expected fix"),
                    "file": string("File path, if specific"),
                    "agent": string("Name of the agent whose work this is, if specific"),
                ], required: ["description"])),
                "criteria": array(object([
                    "criterion": string("The acceptance criterion's number and text, as listed in your instructions"),
                    "status": .object(["type": .string("string"), "enum": .array(CriterionResult.Status.allCases.map { JSONValue.string($0.rawValue) })]),
                    "evidence": string("What shows it: a file and line, a test name, or command output"),
                ], required: ["criterion", "status", "evidence"])),
            ], required: ["outcome", "summary"])
        case .submitResult:
            return object(["summary": string("What you changed and how you verified it")], required: ["summary"])
        case .createPin:
            return object([
                "file": string("Path relative to the repository root"),
                "start_line": .object(["type": .string("integer")]),
                "end_line": .object(["type": .string("integer")]),
                "title": string("One line a reviewer reads first"),
                "tags": array(string("Short tag such as security, migration, money")),
                "explanation": string("Why a human must read this"),
                "confidence": .object(["type": .string("number"), "minimum": .number(0), "maximum": .number(1), "description": .string("How sure you are this is a real problem, from 0 to 1")]),
                "category": .object(["type": .string("string"), "enum": .array(["correctness", "security", "data", "performance", "tests", "design", "style", "nit"].map(JSONValue.string))]),
            ], required: ["file", "start_line", "end_line", "title", "explanation"])
        case .attachEvidence:
            return object([
                "kind": .object(["type": .string("string"), "enum": .array(EvidenceKind.allCases.map { JSONValue.string($0.rawValue) })]),
                "file": string("Path to the screenshot, recording or benchmark output"),
                "title": string("What it shows, in one line"),
                "note": string("Anything the reviewer should know, such as the numbers before and after"),
            ], required: ["kind", "file", "title"])
        case .proposeRun:
            return object([
                "workflow": string("Workflow id from the list in your instructions"),
                "title": string("Short imperative title for the run"),
                "brief": string("What to build and every decision the user made in this conversation"),
            ], required: ["workflow", "title", "brief"])
        case .messageAgent:
            return object([
                "agent": string("The agent's name, as shown in the run status"),
                "message": string("The instruction to pass on"),
            ], required: ["agent", "message"])
        case .listAgents, .openWorktree:
            return object([:], required: [])
        case .spawnAgent:
            return object([
                "agent": .object([
                    "type": .string("string"), "enum": .array(AgentKind.spawnable.map { JSONValue.string($0.rawValue) }),
                    "description": .string("builder edits code in its own worktree; checker is read-only and starts fresh, for reviews and tests. Optional when profile is given"),
                ]),
                "profile": string("An agent profile id from your instructions; it sets the kind, model, skills and instructions"),
                "task": string("What the agents should do, with everything they need to start"),
                "name": string("Base name for the agents; defaults to Builder or Checker"),
                "model": string("Model alias or full name; defaults to sonnet"),
                "count": .object(["type": .string("integer"), "minimum": .number(1), "maximum": .number(Double(AgentRuntime.maxSpawnCount))]),
                "skills": array(string("An installed skill the agents should load, by name")),
            ], required: ["task"])
        case .stopAgent:
            return object(["agent": string("The agent's name, as list_agents shows it")], required: ["agent"])
        case .deleteAgent:
            return object([
                "agent": string("The agent's name, as list_agents shows it"),
                "delete_branch": .object(["type": .string("boolean"), "description": .string("Also delete the agent's git branch. Defaults to false.")]),
            ], required: ["agent"])
        case .askHuman:
            return object([
                "question": string("The question, or the context shared by all questions when you list them in questions"),
                "questions": array(object([
                    "question": string("One decision, with what it affects"),
                    "options": array(string("A short answer the user can pick")),
                ], required: ["question"])),
            ], required: ["question"])
        case .readChat:
            func integer(_ description: String) -> JSONValue { .object(["type": .string("integer"), "description": .string(description)]) }
            return object([
                "request_id": integer("The request id, the number after saturn://chat/ in a link"),
                "daemon": string("The daemon id (a UUID) from ?daemon= in a link; it names the machine that serves the chat. Omit it for chats on this machine"),
                "message_id": integer("A message id from ?message= in a link; that message is marked in the output"),
                "section": .object([
                    "type": .string("string"),
                    "enum": .array(ChatReadRequest.Section.allCases.map { JSONValue.string($0.rawValue) }),
                    "description": .string("overview (default): request, runs and the first messages; messages: every message; run: one run's step history; transcript: one agent's transcript"),
                ]),
                "run_id": integer("The run to read; required for the run section, optional for transcript"),
                "agent": string("Agent name or id; required for the transcript section"),
                "offset": .object(["type": .string("integer"), "minimum": .number(0), "description": .string("Index of the first item to show")]),
                "limit": .object(["type": .string("integer"), "minimum": .number(1), "description": .string("How many items to show; defaults to \(ChatReader.defaultLimit)")]),
            ], required: ["request_id"])
        case .draftSpec:
            return object([
                "title": string("Short title of the spec; it also names the file"),
                "owner": string("Who owns the spec, if the user said"),
                "summary": string("One paragraph: what the change does and why"),
                "brief": string("One or two sentences for the spec card's quick view: what changes, in plain words"),
                "interfaces": array(string("A function, endpoint, type, setting or command the work adds or changes, with its signature")),
                "out_of_scope": array(string("Something this work deliberately doesn't do")),
                "acceptance_criteria": array(string("A checkable statement that is true when the work is done")),
                "verification": string("How to verify the whole change end to end"),
                "workflow": string("The workflow id the run uses, such as feature-delivery; defaults to the open proposal's workflow or feature-delivery"),
                "draft_id": string("In the Commander chat: a short kebab-case id naming this draft, one per prospective task, so several specs can be drafted side by side. Reuse it to revise that draft"),
                "project": string("In the General chat (required there): the name or id of the open project the task runs in, from list_projects; for a project on an SSH host pass name@host, such as api@build-box. Leave it out in a project's chat"),
                "workers": array(object([
                    "role": string("The role id from .saturn/roles that does this part"),
                    "name": string("The worker's display name, such as Django Dev 1"),
                    "reason": string("One short line on what this worker does and why it is needed"),
                    "skills": array(string("An installed skill this worker loads")),
                    "model": string("The model this worker runs. Builders and checkers take one from your provider's crew pair, such as sonnet or opus on Claude"),
                    "model_reason": string("One short line on why this worker gets this model"),
                ], required: ["role", "name"])),
            ], required: ["title", "summary", "acceptance_criteria", "workers"])
        case .proposeSetup:
            let kinds = JSONValue.array(AgentKind.spawnable.map { JSONValue.string($0.rawValue) })
            return object([
                "mission": string("The mission document in markdown: a title, then Mission and Vision sections"),
                "spec_folder": .object([
                    "type": .string("string"), "enum": .array(SetupProposal.specFolders.map(JSONValue.string)),
                    "description": .string("Where the mission and specs live: spec (a folder in the repo) or .saturn/specs (Saturn only)"),
                ]),
                "agents": array(object([
                    "id": string("Lowercase kebab-case id, unique, not general, commander, pilot, builder or checker; it names .saturn/agents/<id>.yaml"),
                    "name": string("Display name, such as Django Builder"),
                    "kind": .object(["type": .string("string"), "enum": kinds]),
                    "model": string("Model alias or full name, such as sonnet or opus"),
                    "description": string("One line on what this agent does"),
                    "instructions": string("Instructions written for this agent; Saturn puts them before its task"),
                ], required: ["id", "name", "kind", "description", "instructions"])),
                "workflow": .object([
                    "type": .string("object"),
                    "description": .string("The workflow, shaped like a .saturn/workflows YAML file as JSON, plus id (lowercase kebab-case). A step's agent can be pilot, builder, checker or one of the agent profile ids above"),
                    "required": .array(["id", "name", "steps"].map(JSONValue.string)),
                ]),
                "make_default": .object(["type": .string("boolean"), "description": .string("Make this workflow the project's default")]),
                "agents_md": object([
                    "commands": string("Markdown body of AGENTS.md's ## Commands section: the exact build, lint and test commands you ran and saw work, one per line"),
                    "stack": string("Markdown body of AGENTS.md's ## Stack section: languages, frameworks and the kind of app"),
                    "purpose": string("Markdown body of the ## Purpose section: what the repo is for and who uses it"),
                    "testing": string("Markdown body of the ## Testing section: what every change must include, in plain words"),
                    "conventions": string("Optional markdown body of the ## Conventions section: repo-wide rules an agent can't work out from the code"),
                    "gotchas": string("Optional markdown body of the ## Gotchas section: traps that cost agents time"),
                ], required: ["commands", "stack", "purpose", "testing"]),
                "area_docs": array(object([
                    "path": string("Relative path of a nested AGENTS.md for one area of the code, such as backend/AGENTS.md"),
                    "body": string("The whole file in markdown: that area's commands, conventions and rules"),
                ], required: ["path", "body"])),
                "testing": object([
                    "expectations": .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("string"), "enum": .array(TestingExpectations.Expectation.allCases.map { JSONValue.string($0.rawValue) })]),
                        "description": .string("What every change must include; an empty list means yolo (nothing beyond the checks)"),
                    ]),
                    "notes": string("Optional extra guidance for builders and checkers"),
                ], required: ["expectations"]),
            ], required: ["mission", "spec_folder", "agents", "workflow", "make_default", "agents_md", "testing"])
        case .replySpec:
            return object([
                "text": string("Your answer to the user's spec feedback, shown on the review page"),
                "draft_id": string("The draft the feedback was about, when several spec pages are open"),
            ], required: ["text"])
        case .createTask:
            return object(["draft_id": string("The approved draft's draft_id; leave it out for the draft without one")], required: [])
        case .listTasks, .listProjects, .mergeQueue:
            return object([:], required: [])
        case .takeMergeConflict, .removeFromMergeQueue:
            return object(["task_id": taskID], required: ["task_id"])
        case .requeueMerge:
            return object([
                "task_id": taskID,
                "summary": string("How you resolved the conflict, or what the user fixed"),
                "checks": array(string("A command you ran, with its result")),
            ], required: ["task_id", "summary"])
        case .reorderMergeQueue:
            return object(["task_ids": array(.object(["type": .string("integer")]))], required: ["task_ids"])
        case .reportToCommander:
            return object([
                "summary": string("One or two lines: what you resolved and the checks you ran, or why you're blocked"),
                "needs_user": .object(["type": .string("boolean"), "description": .string("True when the user must decide or fix something before you can finish")]),
                "question": string("With needs_user: the one question the Commander should ask the user"),
            ], required: ["summary"])
        case .messageMergeAgent:
            return object(["text": string("The message for the merge agent, such as the user's answer")], required: ["text"])
        case .holdMerge:
            return object([
                "task_id": taskID,
                "until_task_id": .object(["type": .string("integer"), "description": .string("The task it waits for; leave out to release the hold")]),
            ], required: ["task_id"])
        case .messageTask:
            return object([
                "task_id": .object(["type": .string("integer"), "description": .string("The task id from list_tasks")]),
                "message": string("The message for the task's Pilot"),
                "daemon": string("The daemon id list_tasks shows for a task on an SSH host; omit it for tasks on this machine"),
            ], required: ["task_id", "message"])
        case .setChatStatus:
            return object([
                "status": .object(["type": .string("string"), "enum": .array(ChatStatusTarget.allCases.map { JSONValue.string($0.rawValue) })]),
                "reason": string("One line shown to the user"),
            ], required: ["status"])
        case .postRepoRating:
            let categoryIDs = JSONValue.array(RepoRubric.ids.map(JSONValue.string))
            let integer: (String) -> JSONValue = { .object(["type": .string("integer"), "minimum": .number(0), "description": .string($0)]) }
            return object([
                "categories": array(object([
                    "id": .object(["type": .string("string"), "enum": categoryIDs]),
                    "points": integer("Points awarded, from 0 to the category's maximum"),
                ], required: ["id", "points"])),
                "fixes": array(object([
                    "id": string("Short unique kebab-case id, such as one-test-command"),
                    "title": string("Imperative title, such as Add one command that runs every test"),
                    "detail": string("One or two sentences: what is wrong today and why it slows agents down"),
                    "category": .object(["type": .string("string"), "enum": categoryIDs]),
                    "points": integer("Points the fix adds; never more than the category is missing"),
                    "effort": string("Rough effort, such as ~10 min or ~2 h · agent"),
                    "where": string("The main file or folder the fix touches"),
                    "prompt": string("The first message of a new Commander chat that makes this fix, complete enough to act on alone"),
                ], required: ["id", "title", "detail", "category", "points", "effort", "where", "prompt"])),
                "report": string("The full report in markdown: the score, each category with its evidence, and the fixes"),
                "summary": string("One sentence for the card, such as Agents can do most work here"),
            ], required: ["categories", "fixes", "report", "summary"])
        case .resolveRunHold:
            return object([
                "run_id": .object(["type": .string("integer"), "description": .string("The run id from Saturn’s message")]),
                "action": .object(["type": .string("string"), "enum": .array(HoldAction.allCases.map { JSONValue.string($0.rawValue) })]),
                "note": string("What you fixed, shown to the user"),
            ], required: ["run_id", "action"])
        }
    }

    public func decode(_ arguments: JSONValue) throws -> HandoffMessage {
        let data = Data(arguments.compactJSON.utf8)
        let decoder = JSONDecoder()
        switch self {
        case .submitPlan: return .plan(try decoder.decode(Plan.self, from: data))
        case .submitVerdict: return .verdict(try decoder.decode(Verdict.self, from: data))
        case .createPin: return .pin(try decoder.decode(PinDraft.self, from: data))
        case .attachEvidence: return .evidence(try decoder.decode(EvidenceDraft.self, from: data))
        case .askHuman:
            guard let question = arguments["question"]?.string, !question.isEmpty else { throw HandoffError.missing("question") }
            let questions = try arguments["questions"].map { try decoder.decode([HumanQuestion].self, from: Data($0.compactJSON.utf8)) } ?? []
            return .question(question, questions.filter { !$0.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        case .submitResult:
            guard let summary = arguments["summary"]?.string else { throw HandoffError.missing("summary") }
            return .result(summary)
        case .proposeRun:
            let proposal = try decoder.decode(RunProposal.self, from: data)
            for (field, value) in [("workflow", proposal.workflow), ("title", proposal.title), ("brief", proposal.brief)]
            where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw HandoffError.missing(field)
            }
            return .proposal(proposal)
        case .messageAgent:
            guard let agent = arguments["agent"]?.string, !agent.isEmpty else { throw HandoffError.missing("agent") }
            guard let message = arguments["message"]?.string, !message.isEmpty else { throw HandoffError.missing("message") }
            return .agentMessage(agent: agent, message: message)
        case .listAgents:
            return .listAgents
        case .spawnAgent:
            guard arguments["agent"]?.string?.isEmpty == false || arguments["profile"]?.string?.isEmpty == false else { throw HandoffError.missing("agent") }
            let request = try decoder.decode(AgentSpawnRequest.self, from: data)
            if request.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HandoffError.missing("task") }
            return .spawnAgent(request)
        case .stopAgent:
            guard let agent = arguments["agent"]?.string, !agent.isEmpty else { throw HandoffError.missing("agent") }
            return .stopAgent(agent)
        case .deleteAgent:
            guard let agent = arguments["agent"]?.string, !agent.isEmpty else { throw HandoffError.missing("agent") }
            return .deleteAgent(agent, deleteBranch: arguments["delete_branch"]?.bool ?? false)
        case .openWorktree:
            return .openWorktree
        case .readChat:
            func integer(_ key: String) -> Int? { arguments[key]?.int ?? arguments[key]?.string.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
            guard let requestID = integer("request_id") else { throw HandoffError.missing("request_id") }
            let sectionName = arguments["section"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let section = sectionName.map(ChatReadRequest.Section.init(rawValue:)) ?? .overview else {
                let names = ChatReadRequest.Section.allCases.map(\.rawValue).joined(separator: ", ")
                throw HandoffError.notAllowed("Unknown section “\(sectionName ?? "")”. Use one of: \(names).")
            }
            let runID = integer("run_id")
            let agent = arguments["agent"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? integer("agent").map(String.init)
            if section == .run, runID == nil { throw HandoffError.missing("run_id") }
            if section == .transcript, agent == nil { throw HandoffError.missing("agent") }
            let daemonText = arguments["daemon"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            let daemon = daemonText.flatMap(DaemonID.init(uuidString:))
            if let daemonText, daemon == nil {
                throw HandoffError.notAllowed("“\(daemonText)” isn’t a daemon id. Pass the UUID from ?daemon= in the chat link, or leave daemon out.")
            }
            return .readChat(ChatReadRequest(
                requestID: Int64(requestID), messageID: integer("message_id").map(Int64.init), section: section,
                runID: runID.map(Int64.init), agent: agent, offset: integer("offset"), limit: integer("limit"), daemon: daemon
            ))
        case .draftSpec:
            let request = try decoder.decode(SpecDraftRequest.self, from: data)
            guard !request.title.isEmpty else { throw HandoffError.missing("title") }
            return .draftSpec(request)
        case .proposeSetup:
            do {
                return .setupProposal(try decoder.decode(SetupProposal.self, from: data))
            } catch let error as DecodingError {
                throw HandoffError.notAllowed("The setup isn’t valid: \(ProjectConfigLoader.describe(error)). Fix it and call \(rawValue) again.")
            }
        case .postRepoRating:
            do {
                return .repoRating(try decoder.decode(RepoRatingDraft.self, from: data))
            } catch let error as DecodingError {
                throw HandoffError.notAllowed("The rating isn’t valid: \(ProjectConfigLoader.describe(error)). Fix it and call \(rawValue) again.")
            }
        case .replySpec:
            guard let text = arguments["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw HandoffError.missing("text") }
            return .replySpec(text, draftId: SpecKey.normalized(arguments["draft_id"]?.string))
        case .createTask:
            return .createTask(draftId: SpecKey.normalized(arguments["draft_id"]?.string))
        case .listTasks:
            return .listTasks
        case .listProjects:
            return .listProjects
        case .mergeQueue:
            return .mergeQueue
        case .takeMergeConflict:
            return .takeMergeConflict(taskID: try Self.taskID(arguments["task_id"], field: "task_id"))
        case .requeueMerge:
            guard let summary = arguments["summary"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else { throw HandoffError.missing("summary") }
            let checks = (arguments["checks"]?.array ?? []).compactMap { $0.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            return .requeueMerge(taskID: try Self.taskID(arguments["task_id"], field: "task_id"), summary: summary, checks: checks)
        case .reorderMergeQueue:
            guard let ids = arguments["task_ids"]?.array, !ids.isEmpty else { throw HandoffError.missing("task_ids") }
            return .reorderMergeQueue(taskIDs: try ids.map { try Self.taskID($0, field: "task_ids") })
        case .holdMerge:
            let until = arguments["until_task_id"].flatMap { $0 == .null ? nil : $0 }
            return .holdMerge(taskID: try Self.taskID(arguments["task_id"], field: "task_id"), untilTaskID: try until.map { try Self.taskID($0, field: "until_task_id") })
        case .removeFromMergeQueue:
            return .removeFromMergeQueue(taskID: try Self.taskID(arguments["task_id"], field: "task_id"))
        case .reportToCommander:
            guard let summary = arguments["summary"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else { throw HandoffError.missing("summary") }
            let needsUser = arguments["needs_user"]?.bool ?? false
            let question = arguments["question"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            if needsUser, question == nil { throw HandoffError.missing("question") }
            return .reportToCommander(MergeReport(summary: summary, needsUser: needsUser, question: question))
        case .messageMergeAgent:
            guard let text = arguments["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw HandoffError.missing("text") }
            return .messageMergeAgent(text)
        case .messageTask:
            guard let taskID = arguments["task_id"]?.int ?? arguments["task_id"]?.string.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else {
                throw HandoffError.missing("task_id")
            }
            guard let message = arguments["message"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty else { throw HandoffError.missing("message") }
            let daemonText = arguments["daemon"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            let daemon = daemonText.flatMap(DaemonID.init(uuidString:))
            if let daemonText, daemon == nil {
                throw HandoffError.notAllowed("“\(daemonText)” isn’t a daemon id. Pass the daemon id list_tasks shows, or leave daemon out.")
            }
            return .messageTask(taskID: Int64(taskID), message: message, daemon: daemon)
        case .setChatStatus:
            let name = arguments["status"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let name, !name.isEmpty else { throw HandoffError.missing("status") }
            guard let status = ChatStatusTarget(rawValue: name) else {
                let names = ChatStatusTarget.allCases.map(\.rawValue).joined(separator: ", ")
                throw HandoffError.notAllowed("Unknown status “\(name)”. Use one of: \(names).")
            }
            let reason = arguments["reason"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            return .setChatStatus(status, reason: reason)
        case .resolveRunHold:
            guard let runID = arguments["run_id"]?.int ?? arguments["run_id"]?.string.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else {
                throw HandoffError.missing("run_id")
            }
            let name = arguments["action"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let name, !name.isEmpty else { throw HandoffError.missing("action") }
            guard let action = HoldAction(rawValue: name) else {
                throw HandoffError.notAllowed("Unknown action “\(name)”. Use one of: \(HoldAction.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            let note = arguments["note"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            return .resolveRunHold(runID: Int64(runID), action: action, note: note)
        }
    }
}

extension HandoffTool {
    static func taskID(_ value: JSONValue?, field: String) throws -> Int64 {
        guard let id = value?.int ?? value?.string.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { throw HandoffError.missing(field) }
        return Int64(id)
    }
}

public enum HandoffError: Error, LocalizedError, Equatable {
    case missing(String)
    case unknownTool(String)
    case notAllowed(String)

    public var errorDescription: String? {
        switch self {
        case .missing(let field): "Missing required field “\(field)”."
        case .unknownTool(let name): "Unknown tool \(name)."
        case .notAllowed(let reason): reason
        }
    }
}
