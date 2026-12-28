---
title: Roadmap specs with dependent tasks
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Owns Packages/SaturnCore: tool schemas and decode, spec document and Lavish rendering, migration, roadmap approval, start-on-merge hooks, ChatStage.waiting, chat.dependents, close/delete withDependents, agent refusal, Commander instructions and tests", model: opus, model_reason: "Engine, protocol and migration work across the pipeline"}
  - {role: developer, name: macOS Dev, reason: "Owns Saturn/ and Packages/SaturnUI: waiting badge on sidebar and Commander rows, task pane, chat banner, close/delete confirmation listing dependents, roadmap tasks on the spec card, render-view fixtures; builds against the frozen contract", model: sonnet, model_reason: UI work against a frozen contract}
  - {role: developer, name: Web Dev, reason: "Owns web/: protocol.ts and records.ts mirrors, chatStage waiting, badge on task rows, task pane and chat heading, roadmap tasks on the spec card, delete warning via chat.dependents; tests against a stubbed daemon", model: sonnet, model_reason: UI/client work against a frozen contract}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews all three branches against the frozen contract, especially that every merge path triggers dependents and that deletion stays scoped", model: opus, model_reason: Cross-area review of engine and protocol changes}
  - {role: qa-tester, name: QA Tester, reason: "Runs the touched suites on the merged work, the end-to-end roadmap flow through the daemon, and checks the screenshots", skills: [qa-engineer], model: sonnet, model_reason: Targeted suites and screenshot checks}
owner: ""
linked_runs: [103]
created: 2026-12-28
brief: "The Commander can draft one roadmap spec listing several tasks and their dependencies, and one approval creates them all. A task waits (\"Waiting on …\") until every task it depends on has merged, then starts by itself from the fresh main."
---

## Summary

Today a big piece of work needs one spec and approval per task, and the Commander has to wait for each task to finish before it creates the next. This adds roadmaps. `draft_spec` takes an optional `tasks` list. Each task has its own title, brief, summary, acceptance criteria and workers, plus `depends_on`, which lists other tasks in the same roadmap by key. One approval creates every task at once. A task with no dependencies starts right away, so independent tasks run in parallel. A task with unmet dependencies is created waiting, with no run and no worktree. It starts automatically from the fresh base branch as soon as every task it depends on has merged, whichever merge path that took. Its Commander gets a note when it starts. While a task waits, the macOS app and the web client show a "Waiting on <task>" badge on its rows and a banner in its chat. If a task fails, its dependents keep waiting until it's retried or closed. Closing or deleting a task that others depend on first warns the user and lists every dependent, including dependents of dependents. If the user confirms, those dependents are deleted. Agents can't close a task that has dependents; they're told to ask the user. `create_task` also takes `depends_on` with existing task ids, so a Vibe task can wait on another task too.

## Interfaces

- MCP `draft_spec`: new optional `tasks: [{ key: string (kebab-case, unique in the draft), title, brief, summary, interfaces?, out_of_scope?, acceptance_criteria: [string], verification?, workers: [worker], depends_on?: [key] }]`. When `tasks` is present, the top-level summary, brief and title describe the roadmap and the top-level `workers` is optional and ignored. Decoding rejects unknown keys in depends_on, a task that depends on itself, and cycles, with a clear error naming the keys
- MCP `create_task`: new optional `depends_on: [int]` (task ids in the same project). Applies to the inline/Vibe path and to a single-task draft
- Spec file front matter: new optional `tasks:` list mirroring the shape above (`depends_on` as keys). Body: one `## Task: <title>` section per task with its Summary, Acceptance criteria and Depends on. Existing single-task specs are unchanged
- `SpecDraftInfo` (chat message JSON) gains optional `tasks: [{ key: string, title: string, brief: string, dependsOn: [string], workers: [SpecWorker] }]`. Web mirror in `web/src/protocol.ts`
- DB migration `v43-task-dependencies`: column `task.dependsOnTaskIds TEXT NULL` (JSON array of task ids). `Chat.dependsOnTaskIds: [Int64]?` in Swift, `dependsOnTaskIds: number[] | null` in `web/src/records.ts` (`toChat`)
- Approving a roadmap draft (`chat.approveSpec`, unchanged args) creates one task per entry. Keys resolve to task ids and are stored in `dependsOnTaskIds`. Tasks with no dependencies start runs immediately, and the rest stay at status `incoming` with no run
- Engine: `ChatSession.startReadyDependents(afterMerging taskId:)` is called from every merge path (`MergeQueue.land`, the direct `RunEngine` merge, `completeQueuedMerge`, `RunEngine+Execution` mergedIntoBase) and once at daemon start for any waiting task whose dependencies have all merged. A ready task starts a fresh run from the base branch and posts `Started <title>: everything it waited on has merged.` in its Commander chat
- `ChatStage` gains `.waiting` (Facts field `waitingOn: [String]`, the unmerged dependency titles). Detail text: `Waiting on <title>`, or `Waiting on <title> +N` for several. Web `chatStage` in `web/src/chats.ts` mirrors it
- New daemon command `chat.dependents` with args `{ chatID: number }`, which returns `{ dependents: [{ id: number, title: string }] }`: transitive, ordered depth-first, excluding closed ones
- `chat.close` and `chat.delete` gain optional arg `withDependents: bool` (default false). If the task has open dependents and the flag is false, they fail with error code `hasDependents` and the message lists the titles. With the flag true, every dependent is deleted (`ChatSession.delete`) and then the task is closed or deleted
- Agent `set_chat_status` closed on a task with open dependents is refused with: `This task has dependent tasks; ask the user to close it from the app.`
- Commander role instructions (`RoleDefinition.swift`, `General.swift`, spec guides) explain roadmaps: when the user asks for a roadmap or multi-step work, draft one spec with `tasks` and `depends_on`, and split it so independent tasks run in parallel

## Out of scope

- Stacking a dependent task on its dependency's branch before it merges
- Depending on tasks in another project or on an SSH host's other daemon
- Editing dependencies after approval
- Cancelling dependents automatically when a task fails (they keep waiting)
- A graph or timeline view of the roadmap
- Web close command: the web client keeps only delete, which gets the dependents warning

## Acceptance criteria

- [ ] A roadmap draft with tasks A, B (depends on A) and C (no dependencies) renders on the spec card and the Lavish review page with each task, its workers and its dependencies. Approving it once creates all three tasks, and A and C start runs immediately while B shows `Waiting on A` with no run or worktree
- [ ] When A merges through the merge queue, B starts a run automatically from the updated base branch within seconds, and the Commander chat gets the start note. The same happens when A merges through the direct merge path
- [ ] A task depending on two tasks starts only after both have merged, and its badge reads `Waiting on <title> +1` while both are pending
- [ ] If A's run fails, B stays waiting. Retrying A until it merges then starts B
- [ ] After a daemon restart, a waiting task whose dependencies merged while the daemon was down starts on launch
- [ ] Closing or deleting A from the macOS app shows a confirmation listing B and anything that depends on B. Confirming deletes them and closes or deletes A, and cancelling changes nothing. Deleting from the web client shows the same warning
- [ ] Closing a task with no dependents works exactly as before, with no dialog
- [ ] `draft_spec` with a cycle, a self-dependency or an unknown key returns an error naming the bad keys, and no draft is saved
- [ ] An agent calling `set_chat_status` closed on a task with dependents gets the refusal message and the task stays open
- [ ] `create_task` inline with `depends_on: [id]` creates a waiting task that starts after that task merges
- [ ] The `Waiting on …` badge shows on macOS sidebar task rows, Commander side-bar task rows, the task pane, and as a banner in the task's chat. The web client shows it on its task rows, task pane and chat heading
- [ ] Existing single-task specs, approvals and tasks behave as before, and the SaturnCore, SaturnUI and web suites stay green

## Verification

Engine: SaturnCore tests cover decoding and validation (cycles, unknown keys), the migration, roadmap approval creating waiting tasks, start-on-merge through every merge path, multi-dependency gating, failure keeping dependents waiting, restart reconciliation, `chat.dependents`, `chat.close`/`chat.delete` with and without `withDependents`, and the agent close refusal. An end-to-end daemon test approves a three-task roadmap with fake `claude` processes, merges A and sees B start. macOS: the unsigned agent build, plus `scripts/render-view` light and dark of the roadmap spec card, a waiting sidebar row, the task pane, the chat banner and the close confirmation, using new fixtures. Web: `npm test` and `npm run build`, with tests for the stage, badge, spec card tasks and the delete warning, plus `npm run screenshots` at phone width of the waiting task row, chat heading and roadmap spec card. QA runs the touched suites under `timeout` on the merged branch and checks the screenshots against the acceptance criteria.
