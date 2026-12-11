---
title: Remove a task from the merge queue
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer 1, reason: "Builds remove end to end: queue engine, daemon command, MCP tool and both clients' buttons share one protocol", model: opus, model_reason: Merge-queue engine and run-state work}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the state handling (blocked, held, conflict) against the spec", model: opus, model_reason: Engine state machine review}
  - {role: qa-tester, name: QA Tester, reason: "Runs the queue suites, the web tests, the unsigned build and screenshots", skills: [qa-engineer], model: sonnet, model_reason: Targeted suites and screenshots}
owner: ""
linked_runs: [95, 98]
created: 2026-12-11
brief: "Adds a \"Remove from queue\" action for a queued, held or failed merge-queue entry. It cancels that task's waiting run, so the queue moves on and the task can be closed."
---

## Summary

Today a task stuck in the merge queue can't be dropped. `reorder` only moves pending items, a failed entry whose error starts with "Blocked:" stops the whole queue (`MergeQueue.isBlocked`) while its run is `queuedToMerge`, and `queuedToMerge` counts as `Run.isActive`, so `chat.close` refuses the task with "A run for this request is still going". Task 160 hit exactly this and needed a manual database edit. This adds `MergeQueue.remove(taskId:)`: for an entry that is queued, held, conflict or failed (never one that is merging), it marks the entry removed (it no longer holds a place, no longer blocks, and no longer shows in the queue), releases any tasks held until it, sets the run to `cancelled`, cleans up the delivery worktree the way a cancelled run does, posts a note in the task chat, and kicks the queue so the next task merges. A conflict or resolving entry also stops its merge-agent work on that task. The action is exposed as a daemon command, as a Commander and merge-agent MCP tool, and as a "Remove from queue" button with a short confirmation on the merge queue cards on macOS and web. Once removed, the task can be closed normally.

## Interfaces

- `MergeQueue.remove(taskId: Int64) throws` in `Packages/SaturnCore/Sources/SaturnCore/Workflow/MergeQueue.swift`; refuses a `merging` entry with a clear error
- New `MergeQueueState.removed` (or equivalent) with `holdsPlace == false`, excluded from `pending`, `isBlocked` and the shown queue entries
- Daemon command `mergeQueue.remove` with args `{ taskId: number }` → the updated queue entries; mirrored in `web/src/protocol.ts` as `REMOVE_FROM_MERGE_QUEUE`
- MCP tool `mcp__saturn__remove_from_merge_queue { task_id }` for the Commander, General and merge agent
- "Remove from queue" button with a confirm step in `Saturn/Views/Chat/MergeQueueCard.swift` and `web/src/components/MergeQueueCard.tsx`, shown for queued, held, conflict and failed entries

## Out of scope

- Removing an entry while it's merging
- Undoing a removal or requeueing a removed task (start a new run instead)
- Changing how conflicts are resolved or how the queue orders tasks
- A general force-close for tasks whose runs are building or in review (only the queued-to-merge case)

## Acceptance criteria

- [ ] Removing a failed "Blocked:" entry at the head of the queue lets the next queued task merge without any other action
- [ ] Removing a queued, held, conflict or failed entry sets its run to cancelled, drops it from the shown queue, and the task can then be closed with chat.close
- [ ] Removing a merging entry is refused with an error and changes nothing
- [ ] Tasks held until the removed task are released and merge in their turn
- [ ] The task chat gets a note saying it was removed from the merge queue; the delivery branch isn't deleted
- [ ] The Commander, General and merge agent can call remove_from_merge_queue; the merge agent's prompt says to use it when the user rules a task out
- [ ] macOS and web merge queue cards show Remove from queue with a confirmation, and the entry disappears after confirming
- [ ] Unit tests cover remove for each state, unblocking the queue, releasing holds and refusing merging; web tests cover the button and the command
- [ ] Screenshots: macOS light and dark of the merge queue card with the button (scripts/render-view), web at phone width

## Verification

Run the MergeQueue and Daemon SaturnCore suites under timeout, plus `npm test` and `npm run build` in web/. In a test, queue two tasks, block the first on uncommitted changes, call mergeQueue.remove on it, and check that the second merges, the first's run is cancelled and chat.close succeeds on it. Build the unsigned app and render the merge queue card with scripts/render-view; take web screenshots at phone width.
