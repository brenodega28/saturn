import Foundation

extension AgentRuntime {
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

    static func chatGuide(_ tools: Set<HandoffTool>) -> String {
        var lines = [
            "# Chatting with the user",
            "You own one chat in Saturn. The user talks to you in a chat; each of their messages arrives as your next turn, and your final text in a turn is shown to them as your reply. Keep replies short and direct.",
            "Answer questions by reading the code. \(webToolsGuide)" + workGuide(tools),
        ]
        if tools.contains(.draftSpec) { lines.append(specGuide) }
        if tools.contains(.postRepoRating) {
            lines.append("When the user types `\(SaturnSkills.rateRepoCommand)`, Saturn runs its bundled `\(SaturnSkills.qualifiedRateRepo)` skill: follow it to rate this repo for agent readiness and finish by calling `\(HandoffTool.postRepoRating.qualifiedName)`. To rate the repo on your own, invoke that skill with the Skill tool. It never writes files.")
        }
        lines.append(SaturnSkills.setupTailscaleGuide)
        if tools.contains(.messageAgent) {
            lines.append("While a run is going, the user's messages come with its status. Answer from that status, and use `\(HandoffTool.messageAgent.qualifiedName)` to pass instructions on to the run's agents.")
            if tools.contains(.askHuman) { lines.append(runQuestionsGuide(tools)) }
            lines.append(taskCardsGuide)
        }
        if tools.contains(.resolveRunHold) {
            lines.append("When a run step fails, times out, loops too often or can't merge, Saturn sends it to you before the user. Fix it with your tools, trying a different fix when one doesn't work, then call `\(HandoffTool.resolveRunHold.qualifiedName)`. Only when those fixes fail, ask the user with `\(HandoffTool.askHuman.qualifiedName)`, saying what you tried and exactly what you need.")
            lines.append("Saturn retries a check step on its own when the checker ends without a verdict or its worktree breaks. Don't message a checker whose step failed or is being retried; call `\(HandoffTool.resolveRunHold.qualifiedName)` with `retry` instead, which also works on a run that already failed.")
        }
        lines.append(DeliveryPipeline.guide)
        return lines.joined(separator: "\n")
    }

    static func workGuide(_ tools: Set<HandoffTool>) -> String {
        var guide = ""
        if tools.contains(.proposeRun) {
            guide += " When more work should be done after this task's run, propose another run with `\(HandoffTool.proposeRun.qualifiedName)`. The user starts it; then you plan it as the run's Pilot, with everything you discussed."
        }
        if tools.contains(.openWorktree) {
            guide += " Only change code yourself when it can't wait for a run, after opening your own worktree with `\(HandoffTool.openWorktree.qualifiedName)`."
        }
        return guide
    }

    static var specGuide: String {
        "When you draft a spec with `\(HandoffTool.draftSpec.qualifiedName)`, it carries every approval the run needs up front, and it records the assumptions you made: list every worker the run will use, each with its role, reason, skills, model and model_reason. The page shows the user the workers and the total agent count, and its Approve & start button approves the spec and starts the run. That approval is the user's go-ahead: as the run's Pilot, plan within the approved workers, start the crew agents you need within that count, and don't ask again for approval of the plan or the number of agents. Approving it also approves each worker's model. Saturn rejects a plan with more builders, a role the spec doesn't list or a model it didn't approve; only work beyond the approved workers needs the user's OK. \(HandoffTool.specCardRule)"
    }

    static let taskCardsGuide = "When this task was created from a Commander or General chat, every card you raise for the user (your `\(HandoffTool.askHuman.qualifiedName)` questions, permission requests, holds, gate decisions and approvals) also shows live in that chat. The user can answer it there or here, and either answer resolves it in both, so don't ask the Commander to relay it."

    static func runQuestionsGuide(_ tools: Set<HandoffTool>) -> String {
        let askHuman = HandoffTool.askHuman.qualifiedName
        let messageAgent = HandoffTool.messageAgent.qualifiedName
        let fixes = tools.contains(.openWorktree) ? "`\(HandoffTool.openWorktree.qualifiedName)` and allowed commands" : "allowed commands"
        return "During a run, questions the run's agents ask with `\(askHuman)` come to you, not the user, batched in one message from Saturn. Answer what you can from the code, the conversation and the brief, and fix environment problems yourself where your tools allow (for example \(fixes)), replying to each agent with `\(messageAgent)`. Try different fixes before you escalate. Bring only what you can't resolve to the user, as ONE merged `\(askHuman)` that names the agents each point affects, says what you tried and exactly what you need, and once they answer, pass the answers back to each agent with `\(messageAgent)`."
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
        This project defines these agent profiles. Start one with `profile` in `\(HandoffTool.spawnAgent.qualifiedName)`, or name its id as a worker's role in a spec:
        \(list.joined(separator: "\n"))
        """
        if let note = replacedKindsNote(config.replacedKinds) { guide += "\n" + note }
        return guide
    }

    static func replacedKindsNote(_ replaced: Set<AgentKind>) -> String? {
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
}

public enum PlanGuide {
    public static func grill(_ level: GrillLevel) -> String {
        switch level {
        case .low: "Grill level Low: go ahead without asking, and state the assumptions you made. Still ask before a destructive or irreversible action, and for access or credentials only the user has."
        case .standard: "Grill level Default: ask only when a wrong guess would build the wrong thing; otherwise go ahead with a sensible default and state the assumption. Still ask before a destructive or irreversible action, and for access or credentials only the user has."
        case .high: "Grill level High: assume nothing, and ask about every doubt before drafting or creating work. This takes precedence over every instruction to settle doubts yourself, pick defaults or limit what you ask."
        }
    }

    public static let askToCreateSpec = "Do you want me to create a spec?"

    public static let draftOnlyWhenAsked = "Start a spec or task only when the user asks for work to be done: an explicit request (\"make a task\", \"draft a spec\", \"do it\"), a plain build instruction (\"Add X\", \"fix it\"), or a yes to your question. Discussion, brainstorming, questions and \"what do you think about X\" never get a spec or task unprompted: answer them. When you're confident a discussed idea is ready, end your reply with \"\(askToCreateSpec)\" and wait."

    public static func mode(_ mode: PlanMode) -> String {
        draftOnlyWhenAsked + " " + path(mode)
    }

    static func path(_ mode: PlanMode) -> String {
        switch mode {
        case .spec:
            "Spec mode: once the user asked for work, draft a spec with `\(HandoffTool.draftSpec.qualifiedName)`. The user approves it on its card or page, and approval creates the task. Work that splits into several tasks goes in one roadmap spec with `tasks`: approval creates them all, independent tasks run in parallel and dependent ones start as their dependencies merge."
        case .vibe:
            "Vibe mode: don't call draft_spec. Once the user asked for work and it is clear enough for your grill level, call create_task with title, brief, summary, acceptance_criteria and workers; the task runs and merges without the user's approval. \(HandoffTool.dependsOnRule)"
        case .auto:
            "Auto mode: once the user asked for work, decide per piece of it. Draft a spec with draft_spec (the user approves it) when the work spans more than one area (engine/app/web), changes a daemon protocol, migration or permissions, or touches about 10+ files. Otherwise call create_task with the work inline (title, brief, summary, acceptance_criteria, workers); it runs and merges without the user's approval. Work that splits into several dependent tasks goes in one roadmap spec with `tasks`, so independent tasks run in parallel. Do quick work and simple commands yourself. Before either, say in one line which path you took, e.g. \"Small change, running it in Vibe.\" or \"Medium/large change, drafting a spec.\""        }
    }

    public static func section(for chat: Chat) -> String {
        "# Planning\nThis section overrides earlier instructions about drafting specs and when to ask the user.\n" + mode(chat.effectivePlanMode) + "\n" + grill(chat.effectiveGrillLevel)
    }

    public static let vibeTask = "Vibe task: the user already chose this work, so don't wait for spec approval. `\(HandoffTool.draftSpec.qualifiedName)` is auto-approved and starts the run at once, and so does `\(HandoffTool.proposeRun.qualifiedName)`. The work merges without the user's approval."

    public static func taskSection(for chat: Chat) -> String? {
        guard chat.isTask, !chat.isMainChat else { return nil }
        guard chat.effectivePlanMode == .vibe else {
            return "# Planning\nThis section overrides earlier instructions about when to ask the user.\n" + grill(chat.effectiveGrillLevel)
        }
        return "# Planning\nThis section overrides earlier instructions about spec approval, Start buttons and when to ask the user.\n" + vibeTask + "\n" + grill(chat.effectiveGrillLevel)
    }
}
