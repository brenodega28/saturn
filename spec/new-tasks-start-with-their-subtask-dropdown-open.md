---
title: New tasks start with their subtask dropdown open
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer, reason: "Adds the cutoff and the default logic in SubtaskDisclosure.swift, writes the unit tests and takes screenshots", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the branch against the acceptance criteria, especially that existing tasks keep their state", model: sonnet}
owner: ""
linked_runs: [63]
created: 2026-12-10
---

## Summary

In the macOS sidebar, each task row's subtask dropdown (Saturn/Views/V5/SubtaskDisclosure.swift) starts closed. The open or closed state is saved per task in AppStorage under `sidebar.subtasksOpen.<daemon>-<chatID>`. After this change, a task created from now on starts with the dropdown open, so you can see every agent working on it right away. Tasks that existed before the change keep their current behaviour: whatever you saved, or closed if you never toggled them. Once you collapse or expand any task, that choice is saved and wins, as it does today. How it works: on first launch after the update, the app saves a one-time cutoff date (`sidebar.subtasksOpenByDefaultSince`) in AppDefaults.store, and the existing value is never overwritten. When a task has no saved state, its default is "open" if it is a kind=task row created at or after that cutoff, and "closed" otherwise. This is a view-only change with no daemon or protocol changes, so one developer builds it and a reviewer checks it. The pinned Lead row spec (lead-row-project-title) edits only PinnedLeadRow.swift, so the two can't interfere.

## Interfaces

- AppDefaults key `sidebar.subtasksOpenByDefaultSince` (Date or time interval), written once when it is missing and never overwritten
- `SubtaskDisclosure.opensByDefault(_ chat: Chat, since cutoff: Date?) -> Bool`: true when chat.kind == .task and chat.createdAt >= cutoff; false when the cutoff is nil or the chat is not a task
- SubtaskList's AppStorage default becomes the result of `opensByDefault` instead of `false`; the storage key is unchanged

## Out of scope

- Changing the saved open/closed state of existing tasks
- Opening the dropdown when a new agent is added to an existing task
- Saturn Remote (web/)
- Other sidebar disclosures (status groups, finished group)
- Any daemon or protocol change

## Acceptance criteria

- [ ] A task created after the update shows its subtask dropdown open in the sidebar as soon as it has workers, with no click needed
- [ ] Collapsing that task's dropdown is remembered across relaunches
- [ ] A task that existed before the update and was never toggled still starts collapsed
- [ ] A task that existed before the update and that you had expanded or collapsed keeps that state
- [ ] The cutoff is written once and is not moved forward by later launches
- [ ] Unit tests in SaturnTests cover opensByDefault: a task after the cutoff, a task before it, a non-task chat, and a nil cutoff
- [ ] `xcodegen generate`, `xcodebuild -scheme Saturn build` and the SaturnTests suite pass

## Verification

Before launching the new build, note one existing task's dropdown state. Build with `xcodegen generate` and `xcodebuild -scheme Saturn build`, run the SaturnTests unit tests, then launch Saturn. Check that the existing tasks keep their previous dropdown state. In the pinned Lead chat, have the Lead draft a tiny spec and approve it. When the new task row appears and its workers start, check that the dropdown is already open and lists the agents. Collapse it, quit and relaunch, and check that it stays collapsed. Take light and dark screenshots of the sidebar with the new task expanded.
