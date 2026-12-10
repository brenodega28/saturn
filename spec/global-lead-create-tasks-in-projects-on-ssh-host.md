---
title: "Global Lead: create tasks in projects on SSH hosts"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the daemon-to-daemon bridge, remote task creation and report mirroring", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the bridge's security (who may create tasks), reconnect handling and duplicate-report safety", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Runs a real cross-host task, including the disconnect cases", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [72]
created: 2026-12-10
---

## Summary

This is the follow-up to the global-lead spec: start it after that spec merges. The global Lead runs on this Mac's daemon. Projects on SSH hosts live in their own `saturnd` with their own database, and today only the app talks to those daemons. This change teaches the local daemon to reach the remote daemons the user has connected, so the global Lead can list their projects, create tasks in them and receive their reports.

**Bridge.** The app already knows each SSH destination it has connected. It registers them with the local daemon (new `Fleet.Register(destination)` command). The local daemon then opens its own `DaemonConnection` to each one, reusing SaturnCore's existing client, and keeps a live subscription to them.

**Listing and creating.** `list_projects` returns remote projects with their host. `draft_spec` accepts a remote project, and the draft stays in the global chat. On approval the local daemon sends the remote daemon a new `chat.createTaskFromSpec` command. The command carries the spec document, the workflow, the workers and an origin reference `{daemon, chatId}`. The remote daemon creates the task (with no local parentChatId) and starts its run as usual.

**Reports back.** The local daemon follows the remote task's stage through its subscription and posts the same TaskReport notes (finished, needs you, ready to merge, failed) into the global chat. It wakes the global Lead with a saturn link that includes the remote daemon. `list_tasks`, `read_chat` and `message_task` work on remote tasks through the bridge.

**When the host is unreachable.** If the host is down, approval fails with a readable error and the card stays open. Reports catch up when the connection returns. One developer builds it, and a reviewer and QA check it.

## Interfaces

- Daemon command `Fleet.Register(destination: SSHDestination)` / `Fleet.Unregister`, which the app sends for every remote daemon it connects; the local daemon persists the list and connects on launch
- Remote daemon command `chat.createTaskFromSpec { projectId, spec, workflow, workers, origin: {daemon, chatId} }` → `{ taskId }`; allowed for paired daemons, not for Saturn Remote web devices
- `list_projects` includes `host` for remote projects; draft_spec and create_task accept them
- `TaskReport` mirroring: the local daemon maps a remote task's stage changes to report notes in the origin chat; links use `saturn://chat/<id>?daemon=<uuid>`
- list_tasks, read_chat and message_task work on remote tasks via the bridge
- Web: no new UI beyond showing the host on remote project labels in spec cards and notes

## Out of scope

- Running the global Lead itself on a remote host
- Moving tasks between machines
- Projects on hosts the app has never connected to

## Acceptance criteria

- [ ] With an SSH host connected, list_projects in the global chat lists its open projects with the host name
- [ ] A spec drafted for a remote project shows 'in <project> · SSH · <host>' on its card; approving it creates and starts a task on that host, visible in that host's project sidebar groups
- [ ] That task's finished, needs-you, ready-to-merge and failed reports land in the global chat and wake the global Lead, with links that open the remote task chat
- [ ] message_task and read_chat work on the remote task from the global Lead
- [ ] Approving while the host is unreachable fails with a readable error and leaves the card open; reports missed while disconnected are posted once it reconnects, without duplicates
- [ ] Saturn Remote web devices can't call chat.createTaskFromSpec
- [ ] SaturnCore tests cover Fleet.Register persistence, createTaskFromSpec, report mirroring with reconnects and the web-device refusal (two DaemonHarness instances)
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Connect an SSH host with an open project. In the global chat, ask for a small change in that project and approve the spec. Confirm that the task runs on the host and shows in its sidebar group, and that the global chat receives its reports and can message the task. Disconnect the host, approve another spec, and check the error. Let a task finish while disconnected, reconnect, and check that the report arrives once. Run the SaturnCore suite, including the two-daemon tests, and the web tests and build. Attach screenshots of a remote spec card and its report notes.
