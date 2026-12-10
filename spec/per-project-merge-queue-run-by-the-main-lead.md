---
title: Per-project merge queue run by the main Lead
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the queue model, the merge processor, the Lead tools and both cards, since each depends on the queue model", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks git safety (no half-merged checkout, ff-only, restart recovery) and the Lead's ask-only-when-needed rules", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Drives several approvals with a real conflict through the queue in a scratch repo, in the app and in Saturn Remote", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [74]
created: 2026-12-10
---

## Summary

Today, approving a task's final step runs Finish, and Finish merges straight away in the project's main checkout (`AgentWorkflowDriver.mergeDelivery`: fetch, ff to origin, `merge --no-ff`, delete the branch). When two tasks finish together, they merge into the same checkout at the same moment, and any conflict fails Finish. Today that left `main` half-merged, and a person had to step in. This change puts a merge queue per project in front of that merge. The main Lead runs the queue: it orders the tasks, resolves conflicts itself, and asks the user only when a conflict truly needs a human decision.

**Flow.** You approve the final step as today. Instead of merging, Finish adds the run to the project's queue, and the run shows as "Queued to merge". A serial processor (one merge at a time per project) takes the head of the queue. It merges the delivery branch onto the latest base in a throwaway integration worktree (detached at base), never in your checkout. When the result is clean, it fast-forwards the base in the main checkout (`merge --ff-only`, after the existing safe-merge checks), pushes when the workflow says so, deletes the branch and completes Finish. The Lead posts a short "Merged “…” into main · <sha>" note.

**Conflicts.** On a conflict, the item becomes "conflict" (with its files), the processor moves on to the next item, and the owning main Lead chat (the task's parent chat, project or global) is woken. The Lead calls `take_merge_conflict`, which gives it a worktree on the task's delivery branch with current main merged in and the conflict markers present. The Lead resolves the conflict, then runs the test suites for the areas the conflicting files touch, with timeouts, plus the builds of the touched areas. It commits and calls `requeue_merge` with a short summary and the commands it ran. The item then goes back into the queue at its old position. The Lead uses ask_human only when the two sides make incompatible product choices it can't reconcile, or when the main checkout is blocked (for example, uncommitted changes); a merge mechanics question is never a reason to ask.

**Order.** The queue is first-in, first-out by approval time. The Lead can reorder it, or hold an item until another merges (for example, a task that builds on another), with `reorder_merge_queue` / `hold_merge`.

**UI.** A compact "Merge queue" card is pinned at the bottom of the main Lead chat, above the composer, whenever the project's queue isn't empty. It shows each item in order with its state (queued, merging, conflict · resolving, held, failed) and the current conflict's files. Saturn Remote gets the same card.

**Workers.** One developer builds it, since the queue model, the driver change, the Lead tools and both UIs depend on each other. A reviewer and QA check it. The main files are AgentWorkflowDriver.swift (mergeDelivery and the end action), RunEngine, a new Workflow/MergeQueue.swift, AppDatabase (migration), Handoff.swift (tools), RequestChat.swift and the web Chat screen. Task 141 (QA trim) may touch AgentWorkflowDriver.swift too, so expect a small rebase.

## Interfaces

- DB migration: table `mergeQueue` (id, projectId, runId, taskId, parentChatId, position, state queued|merging|conflict|resolving|held|merged|failed, conflictFiles JSON, holdUntilTaskId, note, error, enqueuedAt, updatedAt)
- Run status `queuedToMerge` (or a Finish sub-state) shown as 'Queued to merge' in ChatStage/sidebar (macOS and web), until merged → Finished
- SaturnCore `MergeQueue` actor per project: `enqueue(run:)`, `processNext()`, `reorder([taskId])`, `hold(taskId, until:)`, `requeue(taskId, summary:)`; it merges in a detached integration worktree and fast-forwards base in the checkout; at most one merge in flight per project
- End action `merge` in workflows enqueues instead of calling mergeDelivery directly; `clean_up_worktrees` runs after the merge lands
- Lead tools (main Lead chats: project and global): `merge_queue` (list), `take_merge_conflict(task_id)` → worktree path on the delivery branch with main merged in and conflicts present, `requeue_merge(task_id, summary, checks)`, `reorder_merge_queue(task_ids)`, `hold_merge(task_id, until_task_id?)`
- Notes in the parent chat: 'Queued “…” to merge (#n)', 'Merged “…” into main · <sha>', 'Conflict merging “…” in <files>. Resolving.' The last one wakes the Lead with the conflict details
- Daemon protocol: `mergeQueue` items in live state (or a `chat.mergeQueue {projectID}` command plus a `mergeQueueChanged` event), mirrored in web/src/protocol.ts; the developer states the exact shape
- macOS `MergeQueueCard` pinned above the composer of main Lead chats when the queue is non-empty; web `MergeQueueCard` with the same content at phone width

## Out of scope

- Merging without the user's final approval
- Cross-project ordering (each project has its own queue)
- GitHub PR merge queues or remote CI
- Automatic re-review or QA of a conflict resolution (the Lead runs the touched suites and builds; no new review/QA round)
- Rebase and squash methods beyond keeping today's behaviour for workflows that set them

## Acceptance criteria

- [ ] Approving a task's final step adds it to its project's merge queue; the task shows 'Queued to merge' and its parent chat gets a 'Queued … (#n)' note
- [ ] Approving three tasks within seconds merges them one at a time in approval order; the main checkout is never left mid-merge, and each merge posts 'Merged … into main · <sha>'
- [ ] When a queued task conflicts with main, the queue moves on to the next item, the item shows 'conflict' with its files, and the main Lead is woken
- [ ] Given a conflict, the main Lead takes it, resolves it in its own worktree, runs the touched suites (with timeouts) and builds, commits, requeues, and the task then merges, without asking the user
- [ ] The Lead asks the user only when the conflict needs a product decision or the main checkout is blocked (dirty tree); a test covers a dirty checkout raising one ask_human
- [ ] The Lead can reorder the queue and hold a task until another merges; a held task merges right after the one it waits for
- [ ] The Merge queue card shows the items in order with their states and the current conflict's files, in the main Lead chat on macOS and in Saturn Remote at phone width, and disappears when the queue is empty
- [ ] Tasks reporting to the global Lead are queued in their own project, and their conflicts are resolved by the global Lead
- [ ] If the daemon restarts mid-queue, the queue resumes from its stored state with no duplicate merges
- [ ] SaturnCore tests cover enqueue order, serial processing, the integration-worktree merge with ff-only into a clean checkout, conflict handoff, requeue, reorder/hold, the dirty-checkout block and restart recovery, using real git repos; Vitest covers the web card
- [ ] `swift test --package-path Packages/SaturnCore` (filtered to touched suites under timeout, per AGENTS.md), `xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO`, and in web/ `npm test` and `npm run build` pass

## Verification

In a scratch project, approve three small tasks back to back, two of which edit the same line. Confirm that the first two merge in order with notes and the Merge queue card updates live, and that the conflicting one goes to the Lead. Check the Lead takes it, resolves it, runs the touched tests, requeues it and merges it without asking. Leave an uncommitted change in the main checkout, approve another task, and confirm that the Lead asks once. Hold a task behind another and confirm the order. Restart saturnd mid-queue and confirm it resumes. Repeat one approval from the global Lead. Check the card in Saturn Remote at phone width. Attach macOS renders (light and dark) and web screenshots.
