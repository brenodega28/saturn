---
title: Main Lead chat spawns tasks
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "One builder for SaturnCore (model, migration, tools, sub-leads, report-back) and the macOS sidebar/task view; the UI can't be tested without the new model, so no split", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews the branch against the spec, especially the migration and message routing", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Migrates a real DB copy, runs the full main-chat → tasks flow in the app and takes light/dark screenshots", skills: [qa-engineer], model: opus}
owner: ""
linked_runs: [61]
created: 2026-12-10
---

## Summary

Split today's "one chat = one sidebar row" into two things. Each project gets a pinned main Lead chat where the user talks with the Lead. When a piece of work is ready, the Lead drafts its spec there and the user approves it. Approval creates a Task. A Task has its own title, spec, status (open/finished/resolved/closed), approval, one or more runs, and its own sub-lead session with its own chat. The task's sub-lead runs the work just as a chat's Lead runs a run today: planning, holds, agent questions, review and approval. When the task finishes or needs the user, it reports back to the main chat. The left bar lists every task in the project in the existing status groups, each with its subtasks dropdown. A task stays bound to the chat that created it. Starting a new main chat moves the current one to a history menu, and its tasks keep running. Both a chat and a task are rows in the existing request table (`task` table / `Chat` record), told apart by a new `kind` column (chat | task) and `parentChatId`. That way today's per-request machinery (Lead session, spec draft, runs, status, sidebar summary, subtasks) carries over to tasks unchanged. The new parts are the main chat and the task-creation and report-back tools. Migration: each existing chat becomes a history chat that keeps its conversation, plus one task per run. Each task gets the run, its spec and its workers, and a fresh sub-lead chat seeded with the run's brief and spec. The work is done by one developer, because the app UI can't be built or tested without the new daemon model. This change covers the macOS app and the daemon. Saturn Remote keeps working on the existing protocol and gets its new UI in a follow-up.

## Interfaces

- DB migration (AppDatabase): add `kind TEXT NOT NULL DEFAULT 'chat'` (chat|task) and `parentChatId INTEGER NULL` to the `task` table. Each existing row that has runs gets one new kind=task row per run, with parentChatId = the old row, the run's title, and a status taken from the run outcome and the old row's finished/closed state. `run.taskId` and the run's agents move to the new task row, and the spec draft/link moves with the run. The old row keeps its messages and Lead session and becomes a history chat. Rows without runs stay plain chats
- `Chat` record: `kind: RequestKind` (.chat, .task), `parentChatId: Int64?`, plus `isTask`/`isMainChat` helpers. finished/closed/viewed fields apply to tasks. A main chat has no stage and isn't grouped
- Project main chat: `AppDatabase.mainChat(projectId:)` returns the newest open kind=chat row. `NewMainChat(projectId)` is a daemon command that marks the current main chat archived (closedAt with reason .archived) and creates a fresh one
- Main Lead MCP tools: `draft_spec` gains optional `draft_id` so the Lead can hold several specs at once, one per prospective task, each with its own Lavish page. New `create_task(draft_id)` creates a task from an approved draft. The Lavish 'Approve & start' button on a main-chat spec calls the same path. New `list_tasks()` returns this chat's tasks with title, status, stage, current run step and cost. New `message_task(task_id, message)` delivers a message to that task's sub-lead. The main Lead no longer gets `propose_run`, `spawn_agent`, `set_chat_status` or `resolve_run_hold`
- Task sub-lead: started when the task is created. Its first message holds the approved spec and brief, and the task's run starts on the spec's workflow without another approval. It has today's Lead tools (propose_run for follow-up runs, message_agent, resolve_run_hold, ask_human, draft_spec for revisions, plus set_chat_status renamed in its description to set the task status). Run holds, agent questions and review reports go to the sub-lead, never the main Lead
- Report-back: when a task becomes finished, needs the user (ask_human, approval step, unresolved hold) or failed, Saturn posts a short task-update message with a link (saturn://chat/<taskId>) into the task's parent chat, both visible to the user and delivered to the main Lead as its next message
- Lead role prompts: the main-chat Lead prompt describes discuss → draft_spec → approval → task, and monitoring through list_tasks/message_task. The task sub-lead prompt describes running one approved task and reporting through its status
- macOS sidebar (Saturn/Views/V5): a pinned 'Lead' row per open project (respecting the project filter) above the status groups opens that project's main chat. It shows an unread/needs-you mark when a task update is unread. A history menu on the row lists archived main chats and offers 'New Lead chat'. Status groups (Needs you / In progress / Not started / Finished / Closed) list kind=task rows from every chat in the project, each with SubtaskDisclosure. Main chats never appear in the groups
- Task chat view: selecting a task opens its sub-lead chat in ChatColumn as chats open today. ChatHeader shows a 'from <main chat title>' link back to the parent chat. ⌘K finds tasks and main chats
- Saturn Remote compatibility: existing daemon chat-list commands keep their JSON shape and add `kind` and `parentChatId` fields, so web/ keeps loading. Add the two optional fields to web/src/protocol.ts with no UI change

## Out of scope

- Saturn Remote UI for the pinned Lead, task rows and history (follow-up)
- Moving a task to a different chat or merging chats
- Main Lead stopping or closing tasks (it can only list and message them)
- Cross-project tasks or a global Lead across projects
- Redesigning ChatColumn, the right bar or Lavish beyond the parent link and per-draft pages
- Automatically compacting or summarising long main chats

## Acceptance criteria

- [ ] Opening a project shows one pinned 'Lead' row at the top of the sidebar, and clicking it opens that project's main chat
- [ ] In the main chat the Lead can draft two specs (different draft_id) side by side, each with its own Lavish page
- [ ] Approve & start on a main-chat spec creates a task row in the sidebar (Not started → In progress). Its sub-lead session starts with the spec and brief and the run starts without a second approval
- [ ] Selecting the task opens its own chat with the sub-lead, separate from the main chat. The header links back to the main chat
- [ ] Holds, agent ask_human questions and review reports of a task's run go to that task's sub-lead, never to the main Lead
- [ ] When a task finishes, needs the user or fails, a task-update message with a link appears in its parent main chat and the main Lead receives it
- [ ] list_tasks in the main chat returns only that chat's tasks with correct status. message_task delivers to the right sub-lead
- [ ] Tasks from every chat in the project (current and history) show in the Needs you / In progress / Not started / Finished groups with working subtask dropdowns. Main chats never appear in the groups
- [ ] 'New Lead chat' archives the current main chat into the history menu and opens a fresh one. Tasks of the archived chat keep running, stay linked to it, and still report into it
- [ ] The history menu lists archived main chats and opens their conversation
- [ ] After migration an existing chat with two runs appears as a history chat with its full old conversation, plus two task rows. Each task holds its run, spec, workers and status, and has a sub-lead chat seeded with the run's brief and spec. A chat with no runs stays a plain chat
- [ ] The migration runs once and is safe to run on an already-migrated database, with a unit test
- [ ] Unit tests cover the migration, create_task, list_tasks, message_task, report-back routing and sidebar grouping of tasks vs main chats
- [ ] Saturn Remote still loads and lists rows against the new daemon. `npm test` and `npm run build` in web/ pass
- [ ] `swift test --package-path Packages/SaturnCore` and `xcodebuild -scheme Saturn build` pass. Light and dark screenshots of the pinned Lead row, the history menu, task rows and the task chat header are attached

## Verification

Back up the database, then run the migration on a copy of a real database. Check that every old chat with runs became a history chat plus one task per run, with the runs, specs, workers and statuses intact. Build with `xcodegen generate` and `xcodebuild -scheme Saturn build`, then launch Saturn. In a project's pinned Lead chat, ask for two small changes and let the Lead draft two specs. Approve both, and confirm that two task rows appear, each with its own sub-lead chat and running worker subtasks. Answer a question in one task's chat. Confirm the needs-you and finished updates land in the main chat and wake the main Lead. Click 'New Lead chat' while a task is still running. Confirm the old chat moves to history, the task keeps running, and its finish report lands in the archived chat. Run the SaturnCore suite and `npm test` and `npm run build` in web/, open Saturn Remote at phone width to check it still lists rows, and take light and dark screenshots of the sidebar and the task chat.
