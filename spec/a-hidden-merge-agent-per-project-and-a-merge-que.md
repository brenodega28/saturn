---
title: "A hidden merge agent per project, and a Merge Queue group in the sidebar"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "One builder: the new role, tool gating, queue wake routing, hidden listings and the sidebar group all hang off the merge queue and agent kinds. It's engine and protocol work, so Opus", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews the routing, tool gating and hiding against the spec", model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Runs a real two-task conflict end to end and screenshots the Merge Queue group, model: opus}
owner: ""
linked_runs: [82]
created: 2026-12-11
---

## Summary

Today the Commander chat resolves merge-queue conflicts itself: it takes the conflict, gets a worktree, resolves, tests, builds and requeues. This fills the Commander's context and blocks it from talking with the user for many minutes; it handled five conflicts this evening.

**The merge agent.** Each project gets one hidden **merge agent** that owns its queue. When an item conflicts, Saturn wakes the project's merge agent instead of the Commander. The agent then:
1. takes the conflict;
2. resolves it in its own worktree;
3. runs the touched suites with timeouts, plus the builds;
4. commits and requeues.

The agent never appears in the chat list and never talks to the user. It reports to the project's Commander with a short note: what it resolved and the checks it ran, or that it's blocked and why. The Commander tells the user what matters, and asks the user on the agent's behalf when a real product decision or a blocked checkout needs them. The Commander keeps read-only access to the queue (`merge_queue`) plus `reorder_merge_queue` / `hold_merge`. It loses `take_merge_conflict` and `requeue_merge`, which move to the merge agent.

**Merge Queue group.** In the sidebar (and the Saturn Remote drawer), tasks that are approved and waiting to merge, merging, or resolving a conflict leave their usual group. They appear together under a new **Merge Queue** group, in queue order, with their state (queued, merging, resolving, held, failed). Once merged, a task moves to Done as today.

## Interfaces

- A new built-in role `merger` (AgentKind.merger, crew tier, hidden): one per project, created on demand by MergeQueue when an item conflicts and reused after that. It runs read-write in a per-conflict worktree, uses the Pilot-tier mid model (Opus or Neon Medium per the Commander chat's provider) at medium effort, and gets the tools `merge_queue`, `take_merge_conflict`, `requeue_merge` and `report_to_commander`
- `report_to_commander {summary, needs_user?: bool, question?: string}`: posts a note in the project's Commander chat titled `merge-report:<taskId>:<state>` and wakes the Commander. With needs_user, the Commander is told to ask the user with ask_human and relay the answer with `message_merge_agent`
- The Commander loses take_merge_conflict and requeue_merge, keeps merge_queue, reorder_merge_queue and hold_merge, and gains `message_merge_agent {text}`
- Agent and chat listings (app, web, list_agents) hide `merger` agents. They are excluded from chat lists and the agent roster but still count in usage and spend
- ChatGroup gains `.mergeQueue`, which comes before Needs you and Ready to merge and holds tasks whose run has a queue item in queued, merging, conflict, resolving, held or failed state, ordered by queue position, with the state as subtitle. It's mirrored in web/src/chats.ts and protocol.ts, with exact JSON in the report
- The merge-queue wake prompt and RoleDefinition prompts are updated, and the Commander prompt says the merge agent handles conflicts

## Out of scope

- Changing how the queue orders or processes clean merges
- Showing the merge agent's transcript in the UI (it stays readable via read_chat for debugging)
- Merge agents for projects on SSH hosts beyond what the remote daemon already runs locally
- The pinned Merge queue card in the Commander chat stays as is

## Acceptance criteria

- [ ] When a queued item conflicts, the project's merge agent is started (or reused), resolves the conflict, runs the touched suites and builds, requeues it, and the task merges, without the Commander taking any merge tool calls
- [ ] The merge agent never appears in the sidebar, chat lists, the agent roster or list_agents output, and nothing it writes shows in a user-facing chat except the Commander's own relayed notes
- [ ] After each resolution or block, the Commander chat gets one merge report note and the Commander is woken; for a block needing the user, the Commander asks via ask_human and the answer reaches the merge agent
- [ ] Calling take_merge_conflict or requeue_merge from a Commander returns an error pointing to the merge agent
- [ ] Tasks in the queue (queued, merging, resolving, held, failed) are grouped under 'Merge Queue' in the macOS sidebar and the Saturn Remote drawer, in queue order with their state, and leave the group when merged
- [ ] One merge agent per project: two conflicts in the same project are handled one after another by the same agent; conflicts in two projects run in parallel
- [ ] SaturnCore tests (real git repos, fake claude) cover conflict → merge agent → requeue → merged, the report and wake, the needs_user relay, tool gating, hidden listing and the Merge Queue grouping; touched suites under timeout, web npm test and npm run build, and the unsigned xcodebuild pass
- [ ] Light and dark render-view screenshots of the sidebar with a Merge Queue group, plus a phone-width web drawer screenshot, are attached

## Verification

On a dev daemon with a test repo:
1. Approve two tasks that conflict with each other.
2. Watch the second one go to the merge agent, get resolved and requeued, then merge.
3. Check the Commander chat: it gets only the report notes, and its transcript shows no take_merge_conflict calls.
4. Force an unresolvable product conflict and check that the Commander asks the user and relays the answer.
5. Check the sidebar and Remote drawer group, and that the merge agent appears in no listing.
