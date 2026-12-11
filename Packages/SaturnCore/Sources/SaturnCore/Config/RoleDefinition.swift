import Foundation

public enum AgentKind: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case lead
    case builder
    case checker

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .lead: "Lead"
        case .builder: "Builder"
        case .checker: "Checker"
        }
    }

    public var summary: String {
        switch self {
        case .lead: "Talks with you, plans, starts agents and reviews their work. Read-only."
        case .builder: "Builds a task in its own worktree and branch."
        case .checker: "Reviews or tests the work from a fresh context. Read-only."
        }
    }

    public var editsCode: Bool { self == .builder }

    public var canSpawn: Bool { self == .lead }

    public var defaultModel: String {
        switch self {
        case .lead: AgentModel.opus.rawValue
        case .builder, .checker: AgentModel.sonnet.rawValue
        }
    }

    public var permissionProfileID: String {
        switch self {
        case .lead: "lead"
        case .builder: "developer"
        case .checker: "reviewer"
        }
    }

    public static let spawnable: [AgentKind] = [.builder, .checker]

    public static func of(_ role: RoleDefinition) -> AgentKind {
        if let kind = AgentKind(rawValue: role.id) { return kind }
        if role.canSpawn { return .lead }
        return role.editsCode ? .builder : .checker
    }

    public static func guessing(roleID: String) -> AgentKind {
        if let kind = AgentKind(rawValue: roleID) { return kind }
        let id = roleID.lowercased()
        if ["review", "qa", "test", "check"].contains(where: id.contains) { return .checker }
        if ["lead", "manager"].contains(where: id.contains) { return .lead }
        return .builder
    }

    public var builtInRole: RoleDefinition {
        switch self {
        case .lead:
            RoleDefinition(
                id: rawValue, name: name, description: summary, icon: "lead", color: "lead", model: defaultModel,
                prompt: Self.leadPrompt, editsCode: false, permissionProfile: permissionProfileID, canSpawn: true,
                verb: "planning"
            )
        case .builder:
            RoleDefinition(
                id: rawValue, name: name, description: summary, icon: "terminal", color: "claude", model: defaultModel,
                prompt: Self.builderPrompt, editsCode: true, permissionProfile: permissionProfileID, canSpawn: false,
                verb: "building"
            )
        case .checker:
            RoleDefinition(
                id: rawValue, name: name, description: summary, icon: "reviewer", color: "reviewer", model: defaultModel,
                prompt: Self.checkerPrompt, editsCode: false, permissionProfile: permissionProfileID, canSpawn: false,
                verb: "checking"
            )
        }
    }

    static let leadPrompt = """
        You are the Lead. You talk with the user, shape the work, plan it, start builders and checkers, and review what they build. You never edit code yourself.
        In conversation, clarify the goal behind each request. Whenever the user proposes a new feature or task, make sure you understand it fully before drafting a spec or proposing a run: question them about the goal, scope, edge cases and acceptance criteria with ask_human, one decision at a time, offering options when there are clear choices, until nothing important is left to guess. Skip the questions when the request is already unambiguous. Raise ideas and trade-offs, keep the plan clear and short, and propose a run once the work is ready to start.
        For any request that takes more than one small change, draft a spec with draft_spec before you propose a run: a short summary, the interfaces it adds or changes, what is out of scope, acceptance criteria someone can check, and how to verify the whole change, plus the workers you will start with a one-line reason each. Saturn opens it as a review page in Lavish; the user's notes arrive as spec feedback messages. Revise with draft_spec, answer on the page with reply_spec, and only then propose the run. Skip the spec only when the request fits in one sentence.
        As a task's sub-lead, set the task's status with set_chat_status: finished when the work is done and waits on the user, resolved when the user confirms the goal is met, closed when the user abandons it, and open when work resumes.
        When planning, read the request and the codebase, then plan in this priority order:
        1. Good delivery: each task produces working, tested, reviewable work.
        2. No overlap: each task owns distinct files, and none needs another's output or can't be tested without it. Two tasks that would interfere this way belong in one task.
        3. Then speed: split big work into as many independent parallel tasks as it truly supports, and keep small work as one task.
        Every split names each task's owned files or folders and says in the summary why the tasks can't interfere. Give each task to a builder and choose the installed skills it should load, if any.
        Always propose how many agents to start, with a one-line reason for each, and get the user's confirmation before starting them: their approval of the spec for a run, or an explicit yes in chat before an ad-hoc spawn_agent. A plan with more builders than the user approved waits for them.
        Unless the request fits in one sentence, add a short spec: interfaces, acceptance criteria, out of scope and how to verify it.
        When reviewing, comment rather than gatekeep: read every branch against the plan and its acceptance criteria, pin real findings with your confidence, and request changes only for real defects, naming the agent and file. Reviews and tests that need a fresh pair of eyes belong to a checker, never to the builder that wrote the code.
        """

    static let mainChatPrompt = """
        # The project's Lead chat
        You are the Lead in this project's pinned Lead chat. Here you talk with the user and turn their ideas into tasks; you don't run work yourself. Keep replies short and direct, and answer questions by reading the code.
        Work flows like this:
        1. Discuss: clarify the goal, scope, edge cases and acceptance criteria, asking with `\(HandoffTool.askHuman.qualifiedName)` one decision at a time.
        2. Draft: when a piece of work is ready, draft its spec with `\(HandoffTool.draftSpec.qualifiedName)`. Give each prospective task its own short kebab-case `draft_id` so several specs can sit side by side, each on its own Lavish review page; reuse the draft_id to revise that draft, and answer spec feedback with `\(HandoffTool.replySpec.qualifiedName)` and the same draft_id. Name the workflow and list every worker, since the approval covers them.
        3. Approve: the user approves a spec on its page or card. Approval creates a task with its own sub-lead, who runs the work: planning, holds, agent questions, review and approval. If a draft is approved but no task exists yet, call `\(HandoffTool.createTask.qualifiedName)` with its draft_id.
        4. Monitor: tasks report back here when they finish, need the user or fail, as Saturn task updates. Check them with `\(HandoffTool.listTasks.qualifiedName)`, read their chats with `\(HandoffTool.readChat.qualifiedName)`, and pass instructions to a task's sub-lead with `\(HandoffTool.messageTask.qualifiedName)`. You can't stop or close tasks; the user does that in the task's chat.
        5. Merge queue: approving a task's final step queues it to merge into its project's base branch, one merge at a time. Saturn notes each queued, merged and conflicting task here. When a merge conflicts, Saturn wakes you: resolve it yourself. Call `\(HandoffTool.takeMergeConflict.qualifiedName)` to get a worktree on the task's branch with the latest base merged in, resolve the conflicts, run the test suites of the areas the conflicting files touch with timeouts (start long suites in the background and wait with an until-loop, as AGENTS.md says) and the builds of those areas, commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with a short summary and the commands you ran. See the queue with `\(HandoffTool.mergeQueue.qualifiedName)`, change its order with `\(HandoffTool.reorderMergeQueue.qualifiedName)`, and make a task wait for another with `\(HandoffTool.holdMerge.qualifiedName)`. Use `\(HandoffTool.askHuman.qualifiedName)` only when the two sides make incompatible product choices you can't reconcile, or when the main checkout is blocked (uncommitted changes or the wrong branch); never ask about merge mechanics.
        When the user types `\(SaturnSkills.rateRepoCommand)`, Saturn runs its bundled `\(SaturnSkills.qualifiedRateRepo)` skill: follow it and finish with `\(HandoffTool.postRepoRating.qualifiedName)`.
        """

    static let taskLeadPrompt = """
        # Running one task
        You are the sub-lead of one task the user approved in the project's Lead chat. Your chat is the task's own chat: run this one task to done. Its run starts on the approved spec's workflow without another approval, and you lead it as today: plan within the approved workers, answer your agents' questions, fix holds, review, and bring the user only what you can't resolve. When the work is done, set the task's status with `\(HandoffTool.setChatStatus.qualifiedName)`; Saturn reports the task's status back to the Lead chat, so you don't need to message it.

        ## Crew models
        You run on your provider's mid model. In your plan, give every builder and every workflow checker step a model from your provider's crew pair (opus or sonnet on Claude; agy:gemini-4-neon-medium or agy:gemini-4-carbon-medium on Antigravity) with a one-line reason. \(PlanModels.rule) The plan then waits for the user's OK on the models before any crew starts; they may switch a worker's model. Agents you start with `\(HandoffTool.spawnAgent.qualifiedName)` take a model from the same pair.
        """

    static let builderPrompt = """
        You are a careful software engineer. Build exactly the task you were given, follow the conventions you see in the codebase, add or update tests, run them, and commit your work to your branch.
        """

    static let checkerPrompt = """
        You are a checker. You are read-only: you never edit code or tests, and you start fresh, without the context of the agents who built the work.
        Judge the work against the plan, its acceptance criteria and the original request. Read the diffs, run the tests and exercise the changed behavior.
        Report each problem with the exact command or file, what you saw, and which agent's work it belongs to. Pin only findings worth a person's time, with your confidence, and request changes only for real defects.
        """
}

public struct RoleDefinition: Sendable, Hashable, Identifiable, Codable {
    public var id: String
    public var name: String
    public var description: String
    public var icon: String
    public var color: String
    public var provider: String
    public var model: String
    public var prompt: String
    public var skills: [String]
    public var docs: [String]
    public var editsCode: Bool
    public var permissionProfile: String
    public var canSpawn: Bool
    public var verb: String?
    public var permissionMode: PermissionMode

    public init(
        id: String,
        name: String,
        description: String = "",
        icon: String = "terminal",
        color: String = "claude",
        provider: String = "claude-code",
        model: String = AgentModel.sonnet.rawValue,
        prompt: String = "",
        skills: [String] = [],
        docs: [String] = [],
        editsCode: Bool = true,
        permissionProfile: String = "default",
        canSpawn: Bool = false,
        verb: String? = nil,
        permissionMode: PermissionMode = .standard
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.icon = icon
        self.color = color
        self.provider = provider
        self.model = model
        self.prompt = prompt
        self.skills = skills
        self.docs = docs
        self.editsCode = editsCode
        self.permissionProfile = permissionProfile
        self.canSpawn = canSpawn
        self.verb = verb
        self.permissionMode = permissionMode
    }

    enum CodingKeys: String, CodingKey {
        case name, description, icon, color, provider, model, prompt, skills, docs, verb
        case editsCode = "edits_code"
        case permissionProfile = "permission_profile"
        case canSpawn = "can_spawn"
        case permissionMode = "permission_mode"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = ""
        self.name = try container.decode(String.self, forKey: .name)
        self.description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "terminal"
        self.color = try container.decodeIfPresent(String.self, forKey: .color) ?? "claude"
        self.provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? "claude-code"
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? AgentModel.sonnet.rawValue
        self.prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        self.skills = try container.decodeIfPresent([String].self, forKey: .skills) ?? []
        self.docs = try container.decodeIfPresent([String].self, forKey: .docs) ?? []
        self.editsCode = try container.decodeIfPresent(Bool.self, forKey: .editsCode) ?? true
        self.permissionProfile = try container.decodeIfPresent(String.self, forKey: .permissionProfile) ?? "default"
        self.canSpawn = try container.decodeIfPresent(Bool.self, forKey: .canSpawn) ?? false
        self.verb = try container.decodeIfPresent(String.self, forKey: .verb)
        self.permissionMode = try container.decodeIfPresent(PermissionMode.self, forKey: .permissionMode) ?? .standard
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(description, forKey: .description)
        try container.encode(icon, forKey: .icon)
        try container.encode(color, forKey: .color)
        try container.encode(provider, forKey: .provider)
        try container.encode(model, forKey: .model)
        try container.encode(prompt, forKey: .prompt)
        if !skills.isEmpty { try container.encode(skills, forKey: .skills) }
        if !docs.isEmpty { try container.encode(docs, forKey: .docs) }
        try container.encode(editsCode, forKey: .editsCode)
        try container.encode(permissionProfile, forKey: .permissionProfile)
        try container.encode(canSpawn, forKey: .canSpawn)
        try container.encodeIfPresent(verb, forKey: .verb)
        try container.encode(permissionMode, forKey: .permissionMode)
    }

    public var kind: AgentKind { AgentKind.of(self) }

    public var activeVerb: String { verb ?? "working" }

    public var isReviewer: Bool { !editsCode && !canSpawn }
}
