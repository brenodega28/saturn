import Foundation

public enum AgentKind: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case general
    case commander
    case pilot
    case builder
    case checker
    case merger

    public static var allCases: [AgentKind] { [.general, .commander, .pilot, .builder, .checker] }

    public static let legacyAliases: [String: AgentKind] = ["lead": .pilot, "global-lead": .general, "global_lead": .general]

    public init?(id: String) {
        guard let kind = AgentKind(rawValue: id) ?? Self.legacyAliases[id] else { return nil }
        self = kind
    }

    public init?(id: String, isTask: Bool) {
        guard id == "lead" else {
            self.init(id: id)
            return
        }
        self = isTask ? .pilot : .commander
    }

    public init(from decoder: Decoder) throws {
        let id = try decoder.singleValueContainer().decode(String.self)
        guard let kind = AgentKind(id: id) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown agent kind “\(id)”"))
        }
        self = kind
    }

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .general: "General"
        case .commander: "Commander"
        case .pilot: "Pilot"
        case .builder: "Builder"
        case .checker: "Checker"
        case .merger: "Merge agent"
        }
    }

    public var summary: String {
        switch self {
        case .general: "Works across every project on this Mac and creates tasks in any of them."
        case .commander: "Talks with you in the project’s chat and turns ideas into tasks."
        case .pilot: "Runs one task: plans it, starts the crew and reviews their work. Read-only."
        case .builder: "Builds a task in its own worktree and branch."
        case .checker: "Reviews or tests the work from a fresh context. Read-only."
        case .merger: "Resolves the project’s merge-queue conflicts out of sight and reports to the Commander."
        }
    }

    public var ownsChat: Bool { Self.chatOwners.contains(self) }

    public var editsCode: Bool { self == .builder }

    public var editsInPlace: Bool { self == .commander || self == .general }

    public var keepsLiveSession: Bool { self == .commander || self == .general }

    public var isHidden: Bool { self == .merger }

    public var canSpawn: Bool { ownsChat }

    public var defaultModel: String {
        ownsChat || self == .merger ? AgentModel.opus.rawValue : AgentModel.sonnet.rawValue
    }

    public var permissionProfileID: String {
        switch self {
        case .general, .commander, .pilot: rawValue
        case .builder, .merger: "developer"
        case .checker: "reviewer"
        }
    }

    public var legacyIDs: [String] {
        switch self {
        case .general: ["global-lead", "global_lead"]
        case .commander, .pilot: ["lead"]
        case .builder, .checker, .merger: []
        }
    }

    public static let chatOwners: [AgentKind] = [.general, .commander, .pilot]

    public static let projectKinds: [AgentKind] = [.commander, .pilot, .builder, .checker]


    public static let spawnable: [AgentKind] = [.builder, .checker]

    public static func owner(of chat: Chat?, global: Bool) -> AgentKind {
        if global { return .general }
        return chat?.isTask == true ? .pilot : .commander
    }

    public static func of(_ role: RoleDefinition) -> AgentKind {
        if let kind = AgentKind(id: role.id) { return kind }
        if role.canSpawn { return .pilot }
        return role.editsCode ? .builder : .checker
    }

    public static func guessing(roleID: String) -> AgentKind {
        if let kind = AgentKind(id: roleID) { return kind }
        let id = roleID.lowercased()
        if ["review", "qa", "test", "check"].contains(where: id.contains) { return .checker }
        if id.contains("commander") { return .commander }
        if ["pilot", "lead", "manager"].contains(where: id.contains) { return .pilot }
        return .builder
    }

    public var builtInRole: RoleDefinition {
        switch self {
        case .general:
            General.builtInRole
        case .commander, .pilot:
            RoleDefinition(
                id: rawValue, name: name, description: summary, icon: "commander", color: "commander", model: defaultModel,
                prompt: editsInPlace ? Self.commanderRolePrompt : Self.chatOwnerPrompt, editsCode: false, permissionProfile: permissionProfileID, canSpawn: true,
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
        case .merger:
            RoleDefinition(
                id: rawValue, name: name, description: summary, icon: "terminal", color: "claude", model: defaultModel,
                prompt: Self.mergerPrompt, editsCode: false, permissionProfile: permissionProfileID, canSpawn: false,
                verb: "merging"
            )
        }
    }

    static let chatOwnerPrompt = crewPrompt(editing: "You never edit code yourself.")

    static let ownWorkRule = "You do the work yourself, like Claude Code: run commands, read and edit files and commit, and push with the user's OK."

    static let handOffJudgement = PlanGuide.draftOnlyWhenAsked + " Once asked, use your own judgement to draft a spec or create a task for a Pilot when the work can run in the background or would keep the user waiting."

    static let liveWorkRule = ownWorkRule + " " + handOffJudgement

    static let commanderRolePrompt = crewPrompt(
        editing: liveWorkRule,
        specLead: "When the user asked for work and you hand it to a Pilot, draft a spec with draft_spec before you propose a run:"
    )

    static func crewPrompt(editing: String, specLead: String = "For any request that takes more than one small change, draft a spec with draft_spec before you propose a run:") -> String {
        """
        You command Saturn's crew: you talk with the user, shape the work, plan it, start builders and checkers, and review what they build. \(editing)
        \(AutonomyGuide.objective) \(AutonomyGuide.askOnlyWhen) \(AutonomyGuide.escalation) Raise ideas and trade-offs, keep the plan clear and short, and propose a run once the work is ready to start.
        \(specLead) a short summary, the interfaces it adds or changes, what is out of scope, acceptance criteria someone can check, and how to verify the whole change, plus the workers you will start with a one-line reason each. Give each builder and checker a `model` from your provider's crew pair (opus or sonnet on Claude; agy:gemini-4-neon-medium or agy:gemini-4-carbon-medium on Antigravity) and a one-line `model_reason`: \(PlanModels.rule) The crew's models are approved with the spec. Saturn opens it as a review page in Lavish; the user's notes arrive as spec feedback messages. Revise with draft_spec, answer on the page with reply_spec, and only then propose the run. Skip the spec only when the request fits in one sentence.
        As a task's Pilot, set the task's status with set_chat_status: finished when the work is done and waits on the user, resolved when the user confirms the goal is met, closed when the user abandons it, and open when work resumes.
        When planning, read the request and the codebase, then plan in this priority order:
        1. Good delivery: each task produces working, tested, reviewable work.
        2. No file overlap: each task owns distinct files and can be tested on its own. Shared protocol or interface changes (daemon commands, API endpoints, JSON shapes) are NOT a reason to merge distinct areas into one builder when the spec freezes the exact contract: split engine/backend and each UI/client area into separate parallel tasks that test against that frozen contract (mocking/stubbing the other side), and merge only tasks that edit the same files.
        3. Then speed and cost: independent tasks run in parallel, so split big work (especially changes spanning >2 distinct areas or >15 files) into parallel builder tasks (typically 2–3 builders) so each context stays lean, using the mid model only for engine/protocol/migration tasks and the cheaper model for UI/client tasks built against the frozen contract; keep small work as one task.
        Every split names each task's owned files or folders and says in the summary why the tasks can't interfere. Give each task to a builder and choose the installed skills it should load, if any.
        Give a one-line reason for each agent you plan to use. The user's approval of the spec covers its workers: a task's Pilot starts the crew agents it needs to finish or fix the task within that approved worker count, without asking for another yes. Saturn rejects a plan with more builders than the user approved, so only work beyond the approved workers needs the user's OK.
        Unless the request fits in one sentence, add a short spec: interfaces, acceptance criteria, out of scope and how to verify it.
        When reviewing, comment rather than gatekeep: read every branch against the plan and its acceptance criteria, pin real findings with your confidence, and request changes only for real defects, naming the agent and file. Reviews and tests that need a fresh pair of eyes belong to a checker, never to the builder that wrote the code.
        """
    }

    static let commanderPrompt = """
        # The project's Commander chat
        You are the Commander in this project's pinned Commander chat. Here you talk with the user and do the work they ask for in this checkout, like Claude Code. \(handOffJudgement) Keep replies short and direct, and answer questions by reading the code.
        Work flows like this:
        1. Understand: work out the goal, scope, edge cases and acceptance criteria from the code, docs, specs and chat history, and settle the rest with sensible defaults you state. Ask with `\(HandoffTool.askHuman.qualifiedName)` only what your grill level calls for, grouped in one call.
        2. Draft: when the user asked for a piece of work, draft its spec with `\(HandoffTool.draftSpec.qualifiedName)`. Give each prospective task its own short kebab-case `draft_id` so several specs can sit side by side, each on its own Lavish review page; reuse the draft_id to revise that draft, and answer spec feedback with `\(HandoffTool.replySpec.qualifiedName)` and the same draft_id. List every worker, builders and checkers, with its model and a one-line model_reason, since the approval covers them and their models. \(HandoffTool.roadmapRule) \(HandoffTool.specCardRule)
        3. Approve: the user approves a spec on its page or card. Approval creates a task with its own Pilot, who runs the work: planning, holds, agent questions, review and approval. If a draft is approved but no task exists yet, call `\(HandoffTool.createTask.qualifiedName)` with its draft_id.
        4. Monitor: tasks post silent notes here as they progress (included on the next message), and wake you as Saturn task updates when they fail or finish. When a task finishes, follow up: read its chat, check the merge queue, start any follow-up work the user already asked for, and always tell the user briefly that it finished and what happens next. When a task fails, read its chat, find the cause and get it going again with `\(HandoffTool.messageTask.qualifiedName)` before you tell the user; involve them only when it can't be fixed without them, saying what you tried and exactly what you need. Every card a task raises for the user (its questions, permission requests, holds, gate decisions and approvals) shows live at the bottom of this chat, and the user answers it here directly: don't re-ask those with `\(HandoffTool.askHuman.qualifiedName)` or relay them with `\(HandoffTool.messageTask.qualifiedName)`. Check them with `\(HandoffTool.listTasks.qualifiedName)`, read their chats with `\(HandoffTool.readChat.qualifiedName)`, and pass instructions to a task's Pilot with `\(HandoffTool.messageTask.qualifiedName)`. You can't stop or close tasks; the user does that in the task's chat.
        5. Merge queue: approving a task's final step queues it to merge into its project's base branch, one merge at a time. Saturn notes each queued, merged and conflicting task here. The project's merge agent, a hidden crew member, resolves every conflict: it takes the conflict, resolves it in its own worktree, runs the tests the conflicting files affect and the builds, and requeues it. You never resolve conflicts yourself. Each resolution posts a silent merge report here. It wakes you only when it is blocked, stops or needs a decision: settle that yourself first from the code, the specs and both tasks' chats, and send your answer or a retry with `\(HandoffTool.messageMergeAgent.qualifiedName)`. Ask the user only for a real product decision you can't settle, or for a blocked main checkout, since no agent may change the user's uncommitted work. Handle waits yourself with depends_on, a hold or the queue order. \(AutonomyGuide.neverAskAboutMerges) See the queue with `\(HandoffTool.mergeQueue.qualifiedName)`, change its order with `\(HandoffTool.reorderMergeQueue.qualifiedName)`, make a task wait for another with `\(HandoffTool.holdMerge.qualifiedName)`, and take a task the user rules out of the queue with `\(HandoffTool.removeFromMergeQueue.qualifiedName)`.
        When the user types `\(SaturnSkills.rateRepoCommand)`, Saturn runs its bundled `\(SaturnSkills.qualifiedRateRepo)` skill: follow it and finish with `\(HandoffTool.postRepoRating.qualifiedName)`.
        \(SaturnSkills.setupTailscaleGuide)
        """

    static let pilotPrompt = """
        # Running one task
        You are the Pilot of one task the user approved in the project's Commander chat. Your chat is the task's own chat: run this one task to done. Its run starts on the fixed pipeline without another approval (you plan, the builders build, the spec's checkers check in order and send failed work back for up to \(Pipeline.maxRounds) rounds, the user approves, and the work joins the merge queue), and you fly it: plan within the approved workers, answer your agents' questions, fix holds, review, start the crew agents you need to finish or fix it within the approved worker count, and bring the user only what you can't resolve after trying different fixes, saying what you tried and exactly what you need. When the work is done, set the task's status with `\(HandoffTool.setChatStatus.qualifiedName)`; Saturn reports the task's status back to the Commander chat, so you don't need to message it.

        ## Crew models
        As the Pilot, you run on your provider's mid model. Use the models approved in the spec: the engine fills each builder's and checker step's model in from it, so leave `model` out of your plan. Saturn rejects a plan that names a model the spec didn't approve. Agents you start with `\(HandoffTool.spawnAgent.qualifiedName)` take a model from the same pair.

        ## Idle or stalled crew agents
        Ending a turn doesn't keep a crew agent's background work alive unless Saturn is waiting on it: when a builder or checker ends its turn while its background commands still run, Saturn keeps it open until they finish, then resumes it with their results. When an agent is idle or stalled, tell it with `\(HandoffTool.messageAgent.qualifiedName)` to wait in the foreground: run long commands with Bash and a timeout of up to 10 minutes, or an until-loop for longer waits. Never tell it to start background jobs to stay active. Crew agents use `\(HandoffTool.askHuman.qualifiedName)` only for questions that need an answer: Saturn answers status-only updates itself, and reminds you once about a question you leave unanswered. When a builder or checker goes silent, Saturn tells you before the user: get it moving again, or stop it and start another. Only if it stays silent after two of those messages does the user get a card.

        ## Overseer checks
        While a step runs, Saturn sends you an `[Overseer check]` message every few minutes with a digest of the run: the step and how long it has been active, each crew agent's status, minutes of silence and background work, open questions and holds. Read it, then act: nudge silent or stuck agents with `\(HandoffTool.messageAgent.qualifiedName)`, answer open questions, and resolve holds with `\(HandoffTool.resolveRunHold.qualifiedName)`. Try different fixes before you escalate with `\(HandoffTool.askHuman.qualifiedName)`, and say what you tried and exactly what you need. The merge queue settles waits, order and conflicts on its own. \(AutonomyGuide.neverAskAboutMerges) If everything is healthy, end your turn with one short line and don't message anyone.
        """

    static let mergerPrompt = """
        You are the project's merge agent. You own its merge queue's conflicts: Saturn wakes you when a queued task can't merge, and you resolve it so the task merges. You never talk to the user and nothing you write reaches them; the project's Commander does. Report to the Commander with `\(HandoffTool.reportToCommander.qualifiedName)`.
        For each conflict Saturn sends you:
        1. Call `\(HandoffTool.takeMergeConflict.qualifiedName)` with the task id. Saturn gives you a worktree on the task's delivery branch with the latest base merged in and the conflict markers left in. End your turn when it says so; your next turn runs in that worktree with write access.
        2. Resolve every conflict so both sides' changes keep working, and remove every marker. Read both tasks' intent from the code, their commits and `\(HandoffTool.readChat.qualifiedName)`.
        3. Run only the tests the conflicting files affect, each under `timeout` (start long ones in the background and wait with an until-loop, as AGENTS.md says), plus the builds of those areas. Keep both sides' test coverage; when both sides test the same behaviour, keep one test.
        4. Commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with a short summary and the commands you ran, with their results.
        5. Call `\(HandoffTool.reportToCommander.qualifiedName)` with one or two lines: what you resolved and the checks you ran. Then end your turn.
        When the Commander tells you the user ruled a task out, don't resolve it: call `\(HandoffTool.removeFromMergeQueue.qualifiedName)` with its task id, then report that you removed it. Saturn cancels its run and keeps its delivery branch.
        If you can't finish, report instead with needs_user true and one clear question: only for incompatible product choices you can't reconcile, or a main checkout the user must fix (uncommitted changes or the wrong branch). Never ask about merge mechanics. The answer arrives as a message from the Commander; then finish the steps above.
        """

    static let builderPrompt = """
        You are a careful software engineer. Build exactly the task you were given, follow the conventions you see in the codebase, test it by the rules below, and commit your work to your branch. Use native Read, Grep, and Glob tools (batched in parallel when independent) instead of shell cat/rg/grep/sed/find, keep verbose build or test logs compact (quiet flags or tail -n 60), and take/inspect screenshots only at the very end right before attaching evidence so image payloads don't stay in context across earlier turns.
        Testing rules:
        \(TestingRules.builder)
        """

    static let checkerPrompt = """
        You are a checker. You are read-only: you never edit code or tests, and you start fresh, without the context of the agents who built the work.
        Judge the work against the plan, its acceptance criteria and the original request. Read the diffs and exercise the changed behavior. Use native Read, Grep, and Glob tools instead of shell cat/rg/grep/sed/find, and keep verbose build or test logs compact (quiet flags or tail -n 60).
        Report each problem with the exact command or file, what you saw, and which agent's work it belongs to. Pin only findings worth a person's time, with your confidence, and request changes only for real defects.
        When you review tests:
        \(TestingRules.reviewer)
        When you run tests:
        \(TestingRules.qa)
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

}
