---
title: Hide finished tasks from the right bar
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: "Drops the Finished group and adds the empty state in the right bar, plus fixtures, tests and screenshots", model: sonnet, model_reason: Small SwiftUI change in a few files}
  - {role: developer, name: Web Dev, reason: "Removes the Finished stat from the details drawer, plus tests and screenshots", model: sonnet, model_reason: Tiny React change}
  - {role: code-reviewer, name: Reviewer, reason: Checks both branches against the criteria and that no dead code remains, model: sonnet, model_reason: Tiny UI diff}
  - {role: qa-tester, name: QA, reason: "Runs web suites, the unsigned build and both screenshot sets", skills: [qa-engineer], model: sonnet, model_reason: Routine checks and screenshots}
owner: ""
linked_runs: [171]
created: 2026-12-16
brief: "The Mac right bar's Tasks list no longer shows a Finished group. It says \"No active tasks.\" when only finished tasks exist. The web details drawer drops its \"Finished\" stat."
---

## Summary

The Commander and General right bar (Mac, `TasksSection` fed by `CommanderTasks.groups` in `Saturn/Views/MainWindow/Sidebar/ChatSideBarCommanderModel.swift`) lists Needs you, Running, Ready to merge and Finished groups. The user wants finished tasks gone from it. Finished tasks stay reachable from the left bar's subtask dropdown. On the Mac, the `.finished` section is removed from `CommanderTaskSection`, so `CommanderTasks.groups` no longer returns finished tasks. `TasksSection` shows "No active tasks." when there are no groups but the scope has at least one finished task. It keeps "No tasks yet. Ask the Commander to start one." when there are no tasks at all. On web, the "Finished" `Stat` in `web/src/screens/DetailsDrawer.tsx` is removed, along with the `finished` field of `projectStats` if nothing else uses it. There are two builders with no shared files. Mac Dev owns `Saturn/Views/MainWindow/Sidebar/ChatSideBarCommander*.swift`, the render-view fixtures and the Mac tests. Web Dev owns `web/src/screens/DetailsDrawer.tsx`, the `projectStats` helper and `web/test`.

## Interfaces

- Mac: `CommanderTaskSection` cases become needsYou, running, readyToMerge; `CommanderTasks.groups` drops ChatGroup.finished
- Mac: `TasksSection` gains a `hasFinished: Bool` (or equivalent from the caller in ChatSideBarCommanderPane) to choose between "No active tasks." and "No tasks yet. Ask the Commander to start one."
- web: DetailsDrawer stats row without the Finished Stat; `projectStats` drops `finished` if unused elsewhere
- No SaturnCore or protocol change

## Out of scope

- The left bar and its subtask dropdown
- The web ChatsDrawer Finished/Closed history
- Merge queue, Main vs origin and Spend sections

## Acceptance criteria

- [ ] The Mac right bar Tasks list shows no Finished group in Commander or General chats
- [ ] With only finished tasks in scope it reads "No active tasks."; with no tasks at all it reads "No tasks yet. Ask the Commander to start one."
- [ ] Needs you, Running and Ready to merge groups are unchanged
- [ ] The web details drawer shows Active chats, Workers running and Needs you, with no Finished stat
- [ ] Unit tests cover CommanderTasks.groups dropping finished tasks and the empty-state choice; web tests updated; `npm test`, `npm run build` and the unsigned app build pass
- [ ] Screenshots: render-view light and dark of the right bar with running plus finished tasks and with only finished tasks; web phone width of the details drawer

## Verification

Add render-view fixtures for the Commander right bar: one with running and finished tasks (only Running shows) and one with only finished tasks ("No active tasks."). Run the Mac unit tests that cover CommanderTasks. Build the app unsigned. In web/, run npm test, npm run build and npm run screenshots, and check the details drawer.
