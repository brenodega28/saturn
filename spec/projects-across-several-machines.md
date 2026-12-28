---
title: Projects across several machines
status: in-progress
version: 1
workers:
  - {role: developer, name: "Fleet & Sync Dev", reason: "Owns Core/Remote (FleetBridge, router, relay), Core/Git root commit and pull, Storage migrations and records (projectMachine, projectHome, task.machineDaemonId, project.rootCommit), project.addMachine/removeMachine/machines/baseAdvanced/pullBase handlers, and push-after-merge hooks in MergeQueue and the direct merge", model: opus, model_reason: "Daemon-to-daemon protocol, migrations and git sync"}
  - {role: developer, name: Remote Commander Dev, reason: "Owns the guest Commander: chat.setMachine, fleet.ownerTurn/ownerEvent/ownerPermission, history replay, Saturn tool forwarding, and opening RemoteTaskReports and cross-daemon task creation to Commander chats (Core/Pipeline ChatSession*, TaskRouting, RemoteTaskReports, Core/Agents); builds against the frozen router and records contract", model: opus, model_reason: Engine work on sessions and the agent pipeline}
  - {role: developer, name: macOS Dev, reason: "Owns Saturn/ and Packages/SaturnUI: Add/Remove Machine menu items and sheet, MachinePicker in the composer, Commander-on caption, machine labels on task rows and the task pane, folding member rows, render-view fixtures", model: sonnet, model_reason: UI work against a frozen contract}
  - {role: developer, name: Web Dev, reason: "Owns web/: machine label on task rows and the task pane, protocol and records mirrors, tests and screenshots", model: sonnet, model_reason: Small client change}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews all four branches against the frozen contract, especially relay routing, where the guest Commander's tools run, and the safety of auto-pull", model: opus, model_reason: Cross-area review of protocol and engine changes}
  - {role: qa-tester, name: QA Tester, reason: "Runs the full SaturnCore suite on the merged branch, the multi-daemon end-to-end tests, web and SaturnUI suites, and checks screenshots", skills: [qa-engineer], model: sonnet, model_reason: Running suites and checking screenshots}
owner: ""
linked_runs: [104, 113]
created: 2026-12-28
brief: "A project can link the same repo on this Mac and on SSH machines with \"Add Machine\". The chat input bar gets a machine picker that moves the Commander and new tasks to the chosen machine, while the chat stays on the home machine. Merges push to origin and the other machines pull automatically."
---

## Summary

Today the same repo opened locally and over SSH is two unrelated projects, each with its own chats, because every daemon keeps its own database. This adds multi-machine projects. The project where you choose "Add Machine…" becomes the home. You point it at the same repo on this Mac or on an SSH host. Saturn checks that it has the same root commit, refuses otherwise, and links it. The linked project's own row then folds under the home project. Daemons get two-way links: any daemon can reach any other, either directly over an existing connection in either direction or relayed through a daemon that has a link. That means an SSH machine can be home too. When a project has more than one machine, the chat composer shows a machine picker next to Grill and the plan mode. The choice is per chat. With another machine picked, the home daemon doesn't run the Commander itself: the picked machine's daemon starts a Commander in its checkout with the chat history replayed. Its replies, activity, permission prompts and Saturn tool calls stream back and are stored on the home machine, so the chat stays one conversation. New tasks from that chat are created and run on the picked machine and report back like the General's remote tasks do today. When a task merges on any machine, that machine pushes the base branch to origin. The home daemon then tells every other machine to fetch and fast-forward its checkout, and posts a note when one can't. Remove Machine unlinks a machine: its running tasks finish, its tasks stay visible but read-only, and chats pointed at it fall back to home. The web client only shows which machine each task runs on.

## Interfaces

- Git: `GitClient.rootCommit(at:) async throws -> String` (`git rev-list --max-parents=0 HEAD`, the oldest root when there are several). The project gets column `rootCommit TEXT NULL`, filled on open
- Migration `project-machines` (home side): table `projectMachine { id, projectId (home project), daemonId TEXT, memberProjectId INTEGER, path TEXT, name TEXT, addedAt, removedAt NULL }`. Migration `project-home` (member side): table `projectHome { projectId (local), homeDaemonId TEXT, homeProjectId INTEGER, linkedAt, unlinkedAt NULL }`. Migration `chat-machine`: column `task.machineDaemonId TEXT NULL`, where null means the home machine
- Daemon links: `FleetCommands.Register`/`Unregister` now work on any daemon. An existing connection carries commands both ways, so the side that dialled and the side that was dialled can each send. New `FleetRouter.send(_:to daemon: DaemonID)` sends directly when a link exists and otherwise relays through a linked daemon that can reach the target (`fleet.relay { target: DaemonID, command: name, args: JSON }`). Unreachable targets throw `FleetUnreachable(daemon:)`
- `project.addMachine { projectID: Int, machine: { local: true } | { destination: String }, path: String }` → `{ machine: ProjectMachine }`, sent to the home daemon. The home daemon opens the path on the target through the router, compares root commits, and writes `projectMachine` there and `projectHome` on the target. Errors: `differentHistory` (with both root SHAs), `notARepository`, `alreadyLinked`, `unreachable`
- `project.removeMachine { projectID: Int, daemonID: String }` sets `removedAt` and `unlinkedAt`, and moves chats with that `machineDaemonId` back to home. The home machine can't be removed (error `isHome`). `project.machines { projectID }` → `{ home: ProjectMachine, machines: [ProjectMachine] }`, where `ProjectMachine = { daemonID, name, path, memberProjectID, isHome, isReachable, removedAt? }`
- `chat.setMachine { chatID: Int, daemonID: String | null }` sets `task.machineDaemonId`. Allowed only for chats in a project with linked machines. Switching machine ends the current Commander session at its next idle point
- Remote Commander: `fleet.ownerTurn { homeDaemon, homeChatID, memberProjectID, text, attachments, history: [ { kind, text, createdAt } ] }` runs a guest Commander session on the target, in its project checkout, with the same role, grill and plan mode. The history is replayed as the session's opening context on the first turn after a switch. Its events stream back as `fleet.ownerEvent { homeChatID, event }` (assistant text, activity lines, permission requests, turn end), and the home daemon stores them as chat messages. Saturn tool calls the guest makes (create_task, draft_spec, message_task, ask_human, merge_queue and so on) are forwarded to the home daemon and run there against the home chat. Permission answers go back with `fleet.ownerPermission { homeChatID, requestID, decision }`
- Tasks from a chat whose machine isn't home are created on that machine through the existing cross-daemon path (`ChatCommands.CreateTaskFromSpec` with `TaskOriginRef`), now allowed from Commander chats as well as the General. They're listed, messaged, read and reported back through `RemoteTaskReports` as they are for the General
- Sync: after `MergeQueue.land` or a direct merge into base on a linked project, the daemon runs `git push origin <base>`. If the push is rejected, it fetches, fast-forwards and requeues the merge once, then posts a note in the home chat. On success it sends `project.baseAdvanced { homeProjectID, sha }` to home. Home sends `project.pullBase { projectID, sha }` to every other active machine, which runs fetch plus `merge --ff-only origin/<base>` only when the checkout is clean and on base, and replies `{ pulled: Bool, reason?: String }`. Failures post `Couldn't update <machine>: <reason>` in the home Commander chat
- Task summaries (`ChatCommands.TaskSummaries` and web replica rows) carry `machine: { daemonID, name }` for each task. `web/src/protocol.ts` mirrors the new commands it reads (none it sends)
- macOS: an `Add Machine…` / `Remove Machine` pair in the project row menu (`ChatHistoryItems`). An Add Machine sheet offers This Mac (folder picker) or an SSH host (host + path, reusing `RemoteFolderSheet` pieces) and shows the error inline. A `MachinePicker` `ComposerMenu` in `PlanPickers` shows only when the project has 2+ active machines. The machine name appears on task rows, the task pane, and a `Commander on <machine>` caption in the chat header while it's away from home. The linked member project's row is hidden from the sidebar, and its old chats stay in History

## Out of scope

- Machine picker and Add or Remove Machine in the web client (it only shows each task's machine)
- Merging the chat history a member project had before it was linked into the home chat
- Resolving a diverged or dirty checkout during auto-pull (Saturn reports it and leaves it alone)
- Changing which machine is home after linking
- Projects whose origin remote is missing (sync is skipped with a note)
- Running one task across several machines

## Acceptance criteria

- [ ] From a local project, Add Machine with an SSH host and a path to a clone of the same repo links it: the project shows both machines, and the SSH project's own row folds under it
- [ ] Adding a path whose root commit differs fails with a message naming both root commits, and nothing is linked on either daemon
- [ ] A project whose home is an SSH host can add this Mac and a second SSH host. Commands reach the second host through a relay when the two hosts have no direct link
- [ ] The composer shows the machine picker only when the project has 2+ active machines. The choice persists per chat across app restarts
- [ ] With the SSH machine picked, a message to the Commander runs it on the SSH host: a shell command it runs shows that host's hostname and checkout path. The reply, its activity and any permission card appear in the same chat, stored on the home daemon
- [ ] Switching back to home continues the same chat. The home Commander has the earlier turns (including the remote ones) in its context and can refer to them
- [ ] A task created while the SSH machine is picked runs on the SSH daemon (its worktrees are there). It reports back to the home chat, and list_tasks, message_task and read_chat work on it
- [ ] When that task merges on the SSH machine, base is pushed to origin, and the local checkout fast-forwards to the same sha within a minute when it's clean and on base
- [ ] If the other checkout is dirty or not on base, it isn't touched, and the home Commander chat gets `Couldn't update <machine>: <reason>`
- [ ] A push rejected because origin moved is retried once after a fast-forward, and a second failure posts a note instead of looping
- [ ] Remove Machine unlinks it: the picker drops it, chats pointed at it fall back to home, and its running tasks finish and stay listed read-only (no message_task or new tasks). Removing the home machine is refused
- [ ] The web client shows the machine name on task rows and the task pane
- [ ] Single-machine projects and the General's existing remote tasks behave as before, and the SaturnCore, SaturnUI and web suites stay green

## Verification

SaturnCore tests use `DaemonHarness` with three in-process daemons (home, member, relay-only member) linked through custom transports. They cover root-commit matching and refusal, add/remove machine on both sides, routing directly and through a relay, `chat.setMachine`, a guest Commander turn with history replay and streamed events stored on home, forwarded Saturn tool calls, permission relay, a task created on the member reporting back, push after land with one retry, pull fan-out with clean, dirty and off-base checkouts, and restart persistence. The fake `claude` prints its cwd so the test proves where the Commander ran. macOS: the unsigned agent build, plus `scripts/render-view` light and dark of the Add Machine sheet (including the error state), the composer with the machine picker, the header caption and a task row with a machine label, using new fixtures. Web: `npm test`, `npm run build` and `npm run screenshots` of a task row and task pane with a machine label. QA runs the touched suites under `timeout` on the merged branch, including the full SaturnCore suite since several branches merge, and checks the screenshots.
