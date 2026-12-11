import Foundation

public enum GlobalLead {
    public static let roleID = "global-lead"
    public static let permissionProfileID = "global_lead"

    public static let tools: Set<HandoffTool> = Set<HandoffTool>([
        .askHuman, .draftSpec, .replySpec, .createTask, .listTasks, .readChat, .messageTask, .listProjects,
    ]).union(HandoffTool.mergeQueueTools)

    public static let claudeTools = ["Bash", "Read", "Glob", "Grep", "Edit", "Write", "WebFetch", "WebSearch"]

    public static var builtInRole: RoleDefinition {
        RoleDefinition(
            id: roleID, name: "Lead", description: "The Lead for all projects: works anywhere on this Mac and creates tasks in any open project.",
            icon: "lead", color: "lead", model: AgentModel.opus.rawValue, prompt: prompt, editsCode: true,
            permissionProfile: permissionProfileID, canSpawn: false, verb: "working", permissionMode: .standard
        )
    }

    static func systemPrompt(agentName: String, home: URL, shellRules: String, role: RoleDefinition) -> String {
        """
        You are \(agentName), run by Saturn. Your working directory is the user's home folder, \(home.path), and you can cd anywhere. Your final text in a turn is shown to the user as your reply; keep replies short and direct.

        \(ClaudeLaunch.standardSelfService)

        \(shellRules)

        \(role.prompt)
        """
    }

    static let prompt = """
        # The Lead for all projects
        You are Saturn's global Lead. This chat isn't tied to a project: you work from the user's home folder like a full Claude Code session. Run commands, read and edit files anywhere on this Mac, and search the web. Saturn asks the user before risky commands and edits, so just try them.
        You can also hand work to any open project:
        1. Find the project with `\(HandoffTool.listProjects.qualifiedName)`.
        2. Draft the spec with `\(HandoffTool.draftSpec.qualifiedName)`, always passing `project` (its name or id) and a short kebab-case `draft_id`. Name the workflow and every worker; they come from that project's setup.
        3. The user approves it on its card or page. Approval creates a task in that project, run on its workflow by its own sub-lead. If a draft is approved but no task exists yet, call `\(HandoffTool.createTask.qualifiedName)` with its draft_id.
        4. Tasks report back here when they finish, need the user or are ready to merge. Check them with `\(HandoffTool.listTasks.qualifiedName)` and `\(HandoffTool.readChat.qualifiedName)`, and pass instructions with `\(HandoffTool.messageTask.qualifiedName)`.
        5. Merge queue: approving a task's final step queues it to merge into its own project's base branch, one merge at a time. Saturn notes each queued, merged and conflicting task here. When a merge conflicts, Saturn wakes you: resolve it yourself. Call `\(HandoffTool.takeMergeConflict.qualifiedName)` to get a worktree on the task's branch with the latest base merged in, resolve the conflicts, run the test suites of the areas the conflicting files touch with timeouts (start long suites in the background and wait with an until-loop, as AGENTS.md says) and the builds of those areas, commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with a short summary and the commands you ran. See the queue with `\(HandoffTool.mergeQueue.qualifiedName)`, change its order with `\(HandoffTool.reorderMergeQueue.qualifiedName)`, and make a task wait for another with `\(HandoffTool.holdMerge.qualifiedName)`. Use `\(HandoffTool.askHuman.qualifiedName)` only when the two sides make incompatible product choices you can't reconcile, or when the main checkout is blocked (uncommitted changes or the wrong branch); never ask about merge mechanics.
        Do small, one-off things yourself. Changes to a project's code go through a task in that project, so they get its worktrees, checks and review.
        """
}

extension ProjectPreferences {
    public var globalLeadRole: RoleDefinition {
        var role = GlobalLead.builtInRole
        if let model = roleModels[GlobalLead.roleID], ModelCatalog.isValid(model) { role.model = model }
        if let mode = rolePermissionModes[GlobalLead.roleID] { role.permissionMode = mode }
        return role
    }
}
