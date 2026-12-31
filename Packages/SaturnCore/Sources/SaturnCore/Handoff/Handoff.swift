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
    public var draftId: String?
    public var project: String?
    public var tasks: [SpecTask]?

    public init(
        title: String, owner: String? = nil, summary: String = "", brief: String = "", interfaces: [String] = [], outOfScope: [String] = [],
        acceptanceCriteria: [String] = [], verification: String = "", workers: [SpecWorker] = [], draftId: String? = nil,
        project: String? = nil, tasks: [SpecTask]? = nil
    ) {
        self.tasks = tasks
        self.draftId = SpecKey.normalized(draftId)
        self.brief = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        self.project = project?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.workers = workers
        self.title = title
        self.owner = owner
        self.summary = summary
        self.interfaces = interfaces
        self.outOfScope = outOfScope
        self.acceptanceCriteria = acceptanceCriteria
        self.verification = verification
    }

    enum CodingKeys: String, CodingKey {
        case title, owner, summary, brief, interfaces, verification, workers, project, tasks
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
        self.project = try Self.projectReference(in: container)
        let tasks = try container.decodeIfPresent([SpecTask].self, forKey: .tasks)
        if let tasks, !tasks.isEmpty {
            try SpecTask.validate(tasks)
            self.tasks = tasks
            self.workers = []
        } else {
            self.tasks = nil
        }
    }

    public var isRoadmap: Bool { !(tasks ?? []).isEmpty }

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
    case createTask(draftId: String?, inline: SpecDraftRequest? = nil, dependsOn: [Int64] = [])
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
    case manageProject(ProjectAction)
    case appTool(AppToolAction)
    case envTool(EnvToolAction)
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
    public static let roadmapRule = "When the work splits into several tasks, draft one roadmap: pass `tasks` to draft_spec, each with a kebab-case `key`, title, brief, summary, acceptance_criteria, its own workers and `depends_on` naming the keys it must wait for (the top-level workers are then ignored). One approval creates every task: tasks with no dependencies start at once and run in parallel, and each other task waits with no run or worktree until everything it depends on has merged, then starts fresh from the base branch. Split so independent work runs side by side, and add a dependency only when a task really builds on another's merged code."

    public static let dependsOnRule = "To make a new task wait for others, pass their task ids in create_task's `depends_on`; it starts on its own once they all merge."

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
    case openProject = "open_project"
    case cloneProject = "clone_project"
    case createProject = "create_project"
    case renameProject = "rename_project"
    case updateProjectSettings = "update_project_settings"
    case closeProject = "close_project"
    case forgetProject = "forget_project"
    case listApps = "list_apps"
    case startApp = "start_app"
    case stopApp = "stop_app"
    case appLogs = "app_logs"
    case listEnvVars = "list_env_vars"
    case requestEnvVar = "request_env_var"

    public static let mergeQueueTools: Set<HandoffTool> = [.mergeQueue, .reorderMergeQueue, .holdMerge, .removeFromMergeQueue]

    public static let mergerTools: Set<HandoffTool> = [.mergeQueue, .takeMergeConflict, .requeueMerge, .removeFromMergeQueue, .reportToCommander, .readChat]

    public static let chatOwnerTools: Set<HandoffTool> = [.messageAgent, .listAgents, .spawnAgent, .stopAgent, .deleteAgent]

    public static let commanderAppTools: Set<HandoffTool> = [.listApps, .startApp, .stopApp, .appLogs]

    public static let envTools: Set<HandoffTool> = [.listEnvVars, .requestEnvVar]

    static let appGateRule = "Every call posts a Run apps card in this chat and does nothing until the user answers; no earlier answer or setting skips it. End your turn after calling it; Saturn messages you with the result or the denial."

    static let appProjectRule = "It always acts on this chat's own project; leave `project` out."

    public static let serverName = "saturn"

    public var qualifiedName: String { "mcp__\(Self.serverName)__\(rawValue)" }

    public var description: String {
        switch self {
        case .submitPlan:
            "Submit your plan: a short summary, the list of tasks with the files each owns and the installed skills its builder should load, and a short spec (interfaces, acceptance criteria, out of scope, verification). Skip the spec only when the request fits in one sentence. With an approved spec, leave model out: Saturn fills in each builder's and checker step's model from the spec and rejects a model it didn't approve, or a plan with more builders than it lists. In a task chat without a spec, give every task a model and a one-line model_reason, and list each checker step (check:<worker name>, one per checker) in checkers with its model and reason. \(PlanModels.rule) Call once when planning is done, then end your turn."
        case .submitVerdict:
            "Submit your review or test verdict. outcome is approved or changes_requested for reviews, passed or failed for tests. List concrete issues. Then end your turn."
        case .submitResult:
            "Summarize what you built and how you verified it. Call when your task is finished, then end your turn."
        case .createPin:
            "Flag lines a human must read before this work ships: risky logic, security, migrations, money, data loss. Lines refer to the file in your worktree. Reviewers: give your confidence that it’s a real problem and a category; only pin what is worth a person’s time."
        case .attachEvidence:
            "Attach evidence for the user to see with your change: a screenshot or recording of UI you changed, or benchmark output for performance work. The file must be in your worktree or a folder you can read; Saturn keeps a copy."
        case .proposeRun:
            "Propose a run for this request. The user sees it with a Start button; nothing runs until they click it, and if they start it, you plan it. Every run follows the same pipeline: you plan, the builders build, the spec's checkers check, the user approves and it joins the merge queue. Give a short title and a brief with everything the planner needs from this conversation. Then end your turn."
        case .messageAgent:
            "Send an instruction to another agent in this project, by its name. It arrives as that agent's next message. Use it to pass on the user's instructions or to steer the crew you started. An agent a Commander or Pilot started can message only that agent."
        case .listAgents:
            "List every agent in this project with its kind, skills, status, branch, worktree and task."
        case .spawnAgent:
            "Start new agents with a task: builders get their own worktree and branch and edit code; checkers are read-only and start fresh, for reviews and tests. Pass profile to start one of the project's agent profiles: it fills in the kind, model, skills and instructions, and any argument you also pass overrides it. Choose the installed skills each should load. As a task's Pilot, start the agents you need to finish or fix the task within the worker count the user approved, without asking for another yes; only going beyond that count needs the user's OK. They start working on the task right away. When each one ends its turn, its report arrives as your next message, so end your turn after calling this instead of checking on them."
        case .stopAgent:
            "Stop another agent's current turn and drop its queued messages. It keeps its worktree, branch and history and can be messaged again later."
        case .deleteAgent:
            "Delete another agent: stop it, remove its worktree and history, and delete its branch when delete_branch is true. Agents in a running run can't be deleted; stop them instead."
        case .openWorktree:
            "Get your own git worktree and branch so you can change code yourself. Call it only when you must edit files, then end your turn; your next turn runs inside the worktree with write access."
        case .askHuman:
            "Ask the questions you can't answer from the code, docs, specs or chat history. Put shared context in question. When you need several decisions, list each one in questions, with options when there are clear choices; the user answers them one at a time. After calling it, end your turn; the answers arrive as your next message, numbered like your questions."
        case .readChat:
            "Read a Saturn request chat from any project: its messages, runs, run step history and agent transcripts. A link saturn://chat/<request_id>?message=<message_id> maps to request_id and message_id, and its ?daemon=<uuid> maps to daemon; call this tool whenever a message contains such a link. Start with the overview section, then page with offset and limit or pull the messages, run or transcript section."
        case .draftSpec:
            "Create or replace this request’s spec draft: a summary, a brief of one or two plain sentences for the spec card’s quick view, interfaces, out of scope, checkable acceptance criteria, how to verify the whole change, and every worker the run will need (builders you will start and the checkers, such as a code reviewer and a QA tester, that check the build in the order listed), each with a one-line reason, its skills, and its model with a one-line model_reason. Builders and checkers take a model from your provider's crew pair: \(PlanModels.rule) You propose the agent count; the user confirms it by approving the spec. Split builders across distinct areas (such as engine/backend, macOS app, and web client) whenever tasks own distinct files — even when they share a protocol — by freezing the exact command names, arguments, and JSON shapes in `interfaces` so each builder tests against that contract, and assign the cheaper model to UI/client tasks. Saturn renders it as a review page the user annotates in Lavish, with the worker table, the total agent count and an Approve & start button; their notes arrive as chat messages tagged as spec feedback. Send the complete spec each time. Draft a spec only when the user asked for work to be done; starting the run commits it. In Auto mode, once asked, draft a spec when the work spans more than one area (engine/app/web), changes a daemon protocol, migration or permissions, or touches about 10+ files; smaller work goes through create_task inline. Approving the spec is the user’s go-ahead for the plan and the agent count: once approved, don’t ask again for approval of the plan or how many agents to start. Approving the spec also approves each worker's model. Saturn rejects a plan that needs more builders or a new role than the spec lists. \(HandoffTool.roadmapRule) Saturn refuses a roadmap with duplicate or unknown keys, a task that depends on itself, or a dependency cycle. \(HandoffTool.specCardRule)"
        case .replySpec:
            "Answer the user on this request’s spec review page in Lavish, after you handled their spec feedback. The reply shows in the page’s conversation panel and marks the notes you received as done. Keep it short."
        case .proposeSetup:
            "Propose this project's Saturn setup at the end of onboarding: the mission (markdown), where specs live (spec or .saturn/specs), the agent profiles (exactly one builder, with the id developer, plus checkers such as review and QA), the Commands, Stack, Purpose and Testing sections for AGENTS.md plus optional Conventions and Gotchas (agents_md), nested AGENTS.md files with each area's rules (area_docs), and the agreed testing expectations (testing, written to .saturn/testing.yaml; an empty list means yolo). Saturn merges those sections into the existing AGENTS.md and keeps everything else in it. Saturn checks it and returns any problems for you to fix. A valid setup shows the user a card listing every file Saturn will write; nothing is written until they click Apply. Then end your turn."
        case .setChatStatus:
            "Set this task’s status. finished: the work is done and waits on the user; agents, worktrees and branches stay. resolved: the user confirmed the goal is met. closed: the user abandoned it. Resolving or closing deletes the task’s agents, worktrees and branches after your turn ends. open: work resumes. Only open works while a run is going."
        case .postRepoRating:
            "Post this repo's agent-readiness rating as a card in the chat, at the end of the rate-repo skill. Give points for all six rubric categories (\(RepoRubric.categories.map { "\($0.id) 0–\($0.max)" }.joined(separator: ", "))), the fixes that would raise the score (each with a prompt a fresh Commander chat can act on alone, and points no higher than its category is missing), a markdown report and a one-line summary. Saturn checks it, fills in the branch, commit and duration, stores it and returns any problems for you to fix. Then end your turn."
        case .createTask:
            "Create a task in this chat only when the user asked for work to be done. Spec mode: create it from an approved spec draft by passing the draft_id you gave draft_spec (leave it out for the draft without one); Saturn refuses drafts the user hasn't approved and inline spec fields. Vibe mode: pass the work inline instead (title, brief, summary, acceptance_criteria and workers are required; interfaces, out_of_scope and verification are optional; in the General also project); Saturn writes the spec file, approves the workers and the task merges without the user's approval. Auto mode: inline fields take the Vibe path (it merges without approval), and a draft_id takes the Spec path (the user must have approved that draft). The task gets its own Pilot chat seeded with the spec and brief, and its run starts on the fixed pipeline (plan, build, the spec's checkers, approve, merge queue) without another approval. The task reports back here when it finishes, needs the user or fails. \(HandoffTool.dependsOnRule) An approved roadmap draft creates all its tasks at once. Then end your turn."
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
            "Report to the project's Commander after each conflict you resolve or can't: one or two lines on what you resolved and the checks you ran, or why you're blocked. Saturn posts it as a note in the Commander chat, and wakes the Commander when you're blocked or need a decision. Set needs_user and give one question only for incompatible product choices you can't reconcile or a main checkout the user must fix; the Commander settles it or asks the user, and sends you the answer. Then end your turn."
        case .messageMergeAgent:
            "Send a message to this project's hidden merge agent, such as your own answer or the user's to the question in its merge report, or an instruction to try again after it stopped. It arrives as the merge agent's next message."
        case .listApps:
            "List the apps Saturn runs for this project: each named instance with its command, folder, branch, state (starting, running, stopped or failed), ports and exit code."
        case .startApp:
            "Start a named app instance for this project, such as `web` or `api`, so the user can try it. command defaults to the project's run command, directory to the project folder (a relative path is resolved inside it) and port to the project's base port, passed as PORT. Refused while an instance with that name is still running. \(HandoffTool.appProjectRule) \(HandoffTool.appGateRule)"
        case .stopApp:
            "Stop a named app instance of this project: Saturn ends its whole process group. \(HandoffTool.appProjectRule) \(HandoffTool.appGateRule)"
        case .appLogs:
            "Read the last lines a named app instance of this project printed, oldest first (default 200). \(HandoffTool.appProjectRule)"
        case .listEnvVars:
            "List the environment variables this project's setup script, checks and apps get: each name, whether it has a value and whether someone asked the user for one. Values are never shown to agents."
        case .requestEnvVar:
            "Ask the user for a value for an environment variable this project needs, such as an API key a check or the app reads. Give its name (capital letters, digits and underscores) and why it's needed. Saturn posts the request in the Commander chat; the user enters the value in Saturn and it reaches the setup script, checks and apps, never agents. Don't wait for it in this turn."
        case .holdMerge:
            "Hold a queued task until another task merges, for example one that builds on it; it then merges right after that task. Leave until_task_id out to release the hold."
        case .removeFromMergeQueue:
            "Remove a task from the merge queue when the user rules it out. Saturn cancels its run, cleans up its worktrees and keeps its delivery branch, releases tasks held until it, and starts the next merge. A task that is merging right now can't be removed."
        case .resolveRunHold:
            "Resolve a run hold Saturn sent you: a failed, timed-out or looping step of this chat’s run, or gate findings in a Vibe task. Fix the problem first, then pick retry (run the failed step again), continue (allow one more loop round) or fail (stop the run). These do exactly what the user’s Retry, Continue once and Fail buttons do. For gate findings, continue accepts them and retry sends the work back to the builders with them."
        case .openProject:
            "Open a folder on this Mac as a Saturn project, by its absolute path (~ is expanded). \(HandoffTool.projectGateRule)"
        case .cloneProject:
            "Clone a git repository into a new folder on this Mac and open it as a Saturn project. The destination must not exist yet. \(HandoffTool.projectGateRule)"
        case .createProject:
            "Create a new project: Saturn makes the folder <parent_directory>/<name>, runs git init with an empty initial commit and opens it. Refused when that folder exists and isn't empty. \(HandoffTool.projectGateRule)"
        case .renameProject:
            "Rename a Saturn project. Only its name in Saturn changes, never the folder. \(HandoffTool.projectReferenceRule) \(HandoffTool.projectGateRule)"
        case .updateProjectSettings:
            "Change some of a project's settings; fields you leave out keep their values, and Saturn applies its usual limits. \(HandoffTool.projectReferenceRule) \(HandoffTool.projectGateRule)"
        case .closeProject:
            "Close a project: it leaves the sidebar and stops taking tasks, while its chats and history stay in Saturn and the folder stays on disk. \(HandoffTool.projectReferenceRule) \(HandoffTool.projectGateRule)"
        case .forgetProject:
            "Forget a project: Saturn removes it with its chats and history; the folder stays on disk. \(HandoffTool.projectReferenceRule) \(HandoffTool.projectGateRule)"
        }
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
