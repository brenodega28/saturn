import Foundation

extension HandoffTool {
    public var inputSchema: JSONValue {
        func string(_ description: String) -> JSONValue { .object(["type": .string("string"), "description": .string(description)]) }
        let taskID: JSONValue = .object(["type": .string("integer"), "description": .string("The task id from merge_queue")])
        let projectReference = string("The project's name or id from list_projects; leave it out in a Commander chat")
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
                        "description": .string("Who builds this task: always builder. Reviews and tests run in the spec's checker steps after the build."),
                    ]),
                    "skills": array(string("An installed skill the builder should load for this task")),
                    "files": array(string("A file or folder this task owns")),
                    "model": string("The builder’s model, from your task’s crew pair: opus or sonnet on Claude, agy:gemini-4-neon-medium or agy:gemini-4-carbon-medium on Antigravity. Leave it out with an approved spec: Saturn fills in the approved model. Required in a task chat without a spec."),
                    "model_reason": string("One line on why this model fits the task"),
                ], required: ["title"])),
                "checkers": array(object([
                    "step": string("The checker step id: check:<worker name>, such as check:Code Reviewer"),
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
                "title": string("Short imperative title for the run"),
                "brief": string("What to build and every decision the user made in this conversation"),
            ], required: ["title", "brief"])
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
            let worker = object([
                "role": string("The role id from .saturn/roles that does this part"),
                "name": string("The worker's display name, such as Django Dev 1"),
                "reason": string("One short line on what this worker does and why it is needed"),
                "skills": array(string("An installed skill this worker loads")),
                "model": string("The model this worker runs. Builders and checkers take one from your provider's crew pair, such as sonnet or opus on Claude"),
                "model_reason": string("One short line on why this worker gets this model"),
            ], required: ["role", "name"])
            return object([
                "title": string("Short title of the spec; it also names the file"),
                "owner": string("Who owns the spec, if the user said"),
                "summary": string("One paragraph: what the change does and why"),
                "brief": string("One or two sentences for the spec card's quick view: what changes, in plain words"),
                "interfaces": array(string("A function, endpoint, type, setting or command the work adds or changes, with its signature")),
                "out_of_scope": array(string("Something this work deliberately doesn't do")),
                "acceptance_criteria": array(string("A checkable statement that is true when the work is done")),
                "verification": string("How to verify the whole change end to end"),
                "draft_id": string("In the Commander chat: a short kebab-case id naming this draft, one per prospective task, so several specs can be drafted side by side. Reuse it to revise that draft"),
                "project": string("In the General chat (required there): the name or id of the open project the task runs in, from list_projects; for a project on an SSH host pass name@host, such as api@build-box. Leave it out in a project's chat"),
                "workers": array(worker),
                "tasks": array(object([
                    "key": string("Kebab-case id of this task, unique in the roadmap, such as engine-api"),
                    "title": string("Short title of this task"),
                    "brief": string("One or two plain sentences on what this task changes"),
                    "summary": string("One paragraph: what this task does"),
                    "interfaces": array(string("An interface this task adds or changes, frozen so dependent tasks can build on it")),
                    "out_of_scope": array(string("Something this task deliberately doesn't do")),
                    "acceptance_criteria": array(string("A checkable statement that is true when this task is done")),
                    "verification": string("How to verify this task end to end"),
                    "workers": array(worker),
                    "depends_on": array(string("The key of a task in this roadmap that must merge before this one starts")),
                ], required: ["key", "title", "brief", "summary", "acceptance_criteria", "workers"])),
            ], required: ["title", "summary", "acceptance_criteria"])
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
            ], required: ["mission", "spec_folder", "agents", "agents_md", "testing"])
        case .replySpec:
            return object([
                "text": string("Your answer to the user's spec feedback, shown on the review page"),
                "draft_id": string("The draft the feedback was about, when several spec pages are open"),
            ], required: ["text"])
        case .createTask:
            var properties: [String: JSONValue] = [:]
            if case .object(let spec) = HandoffTool.draftSpec.inputSchema, case .object(let fields)? = spec["properties"] { properties = fields }
            properties["draft_id"] = string("Spec mode, or Auto mode for drafted work: the approved draft's draft_id; leave it out for the draft without one. Ignored in Vibe mode")
            properties["title"] = string("Vibe mode, or Auto mode for small work (required there): short title of the task; it also names the spec file")
            properties["tasks"] = nil
            properties["depends_on"] = array(.object([
                "type": .string("integer"),
                "description": .string("The id of a task in this project, from list_tasks, that must merge before this one starts"),
            ]))
            return object(properties, required: [])
        case .listTasks, .listProjects, .mergeQueue:
            return object([:], required: [])
        case .openProject:
            return object(["path": string("Absolute path of the folder to open")], required: ["path"])
        case .cloneProject:
            return object([
                "url": string("The git URL to clone"),
                "destination": string("Absolute path of the new folder to clone into; it must not exist yet"),
            ], required: ["url", "destination"])
        case .createProject:
            return object([
                "name": string("The new project's folder name"),
                "parent_directory": string("Absolute path of the folder to create it in"),
            ], required: ["name", "parent_directory"])
        case .renameProject:
            return object(["project": projectReference, "name": string("The project's new name")], required: ["name"])
        case .updateProjectSettings:
            let integer: (String) -> JSONValue = { .object(["type": .string("integer"), "description": .string($0)]) }
            return object([
                "project": projectReference,
                "settings": object([
                    "max_concurrent_agents": integer("How many agents may run at once"),
                    "setup_script": string("Shell script run in each new worktree"),
                    "base_port": integer("First port handed to worktrees"),
                    "idle_cleanup_minutes": integer("Minutes before idle worktrees are cleaned up"),
                    "setup_timeout_minutes": integer("Minutes the setup script may run"),
                    "review_capacity": integer("How many tasks may wait for review at once"),
                    "run_command": string("Command that runs the project"),
                    "oversight_minutes": integer("Minutes between oversight checks"),
                ], required: []),
            ], required: ["settings"])
        case .closeProject, .forgetProject:
            return object(["project": projectReference], required: [])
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
                "question": string("With needs_user: the one question the Commander should settle, or ask the user if it can't"),
            ], required: ["summary"])
        case .messageMergeAgent:
            return object(["text": string("The message for the merge agent, such as the answer to its question or an instruction to try again")], required: ["text"])
        case .listApps:
            return object([:], required: [])
        case .startApp:
            return object([
                "name": string("A short name for this instance, such as web or api; unique among the project's running apps"),
                "command": string("The shell command to run; defaults to the project's run command"),
                "directory": string("The folder to run it in, absolute or relative to the project; defaults to the project folder"),
                "port": .object(["type": .string("integer"), "description": .string("The port passed as PORT; defaults to the project's base port")]),
                "project": string("Leave out: the tool acts on this chat's own project"),
            ], required: ["name"])
        case .stopApp:
            return object([
                "name": string("The instance name from list_apps"),
                "project": string("Leave out: the tool acts on this chat's own project"),
            ], required: ["name"])
        case .appLogs:
            return object([
                "name": string("The instance name from list_apps"),
                "lines": .object(["type": .string("integer"), "description": .string("How many of the last lines to return; defaults to 200")]),
                "project": string("Leave out: the tool acts on this chat's own project"),
            ], required: ["name"])
        case .listEnvVars:
            return object([:], required: [])
        case .requestEnvVar:
            return object([
                "name": string("The variable name, such as STRIPE_API_KEY: capital letters, digits and underscores"),
                "reason": string("Why the project needs it, in one line the user reads"),
            ], required: ["name", "reason"])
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
}
