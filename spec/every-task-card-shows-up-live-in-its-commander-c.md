---
title: Every task card shows up live in its Commander chat
status: in-progress
version: 1
workers:
  - {role: developer, name: Core+Mac Dev, reason: "Builds the generic child-task card mirroring in RequestThread, the TaskReport wake policy, the guide text and the Mac rendering, which depends directly on the Core types.", model: opus, model_reason: Engine thread model plus app wiring across Core and Saturn/.}
  - {role: developer, name: Web Dev, reason: "Mirrors the child-task cards in web thread.ts and ThreadRow, built against the frozen item shape.", model: sonnet, model_reason: Client-only change in web/ against a fixed contract.}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks both branches against the spec, looking for duplicate cards and wrong ids.", model: opus, model_reason: Cross-area review of thread logic.}
  - {role: qa-tester, name: QA Tester, reason: "Runs the end-to-end flow, the touched suites and the screenshots.", skills: [qa-engineer], model: sonnet, model_reason: Runs suites and screenshots against a clear checklist.}
owner: ""
linked_runs: [129]
created: 2026-12-12
brief: "Every card a task raises (questions, permission prompts, gates, failures, approvals, notices) also appears live in the chat that owns the task, usually the project's Commander chat. The user can answer each one there without the Commander having to relay it."
---

## Summary

Today only two kinds of task card reach the Commander chat: ready-to-merge approvals and gate decisions. They are anchored to `task-report` notes (`RequestThread.taskCard(after:)`, and `taskReportApproval`/`taskReportGate` in `web/src/thread.ts`). Everything else, such as a Pilot or crew ask_human question, a permission prompt, a failure or loop-limit hold, or an open notice, only wakes the Commander. The Commander then has to relay it through ask_human and message_task. This task replaces that with generic mirroring. The owner chat's thread includes every live, needs-the-user item of each open child task: open questions, held runs and delivering approvals, pending permission requests, and open notices. Each one is rendered with the same card the task chat uses and is answered with the same daemon commands, using the task's own IDs. A small header names the task and links to `saturn://chat/<taskId>`. Mirrored cards sit at the bottom of the owner chat with the other live items, grouped by task in the order they were raised. A card disappears from both chats as soon as it is resolved in either one. The `task-report` note stays as the timeline record. The note-anchored `.taskApproval`/`.taskGate` items and the Mac `TaskApprovalCard`/`TaskGateCard` and web `TaskGateCard` are removed or folded into the generic path, so no card ever shows twice. TaskReport stops waking the Commander for `needs-you` and `gate-decision`, because those are now cards the user answers directly. It still wakes the Commander for `failed`, and the silent notes stay. The Commander and Pilot guide text in `TaskReport.chatOwnerPrompt` and `AgentRuntime+Guides.swift` is updated to say that task cards reach the user directly, so the Commander shouldn't re-ask them. Ownership: Builder A (opus) owns `Packages/SaturnCore` and `Saturn/`. The Mac app builds `RequestThread` from Core types, so the two can't be split. Builder B (sonnet) owns `web/`, which builds its thread client-side from synced records. The daemon commands and record shapes are unchanged, so the two builders don't touch each other's files.

## Interfaces

- Core: `RequestThread.Item.taskCard(task: Chat, item: Item)` wraps a child task's live item (openQuestion, hold, notice, or a pending permission ChatMessage). The id is `task-<taskId>-<inner id>`, and `isLive` is true. `RequestThread.init` gains `childTasks: [ChildTaskCards]` (default `[]`), where `struct ChildTaskCards { task: Chat; items: [Item] }` is built by a Core helper from the child task's messages, runs, timelines, requests and held run IDs using the same live-item rules as the task's own thread.
- Core: `.taskApproval` and `.taskGate` cases removed (or never emitted) in favour of `.taskCard`; `RequestThread.taskCard(after:)` removed.
- Core: `TaskReportState.wakesCommander` is true only for `.failed`.
- Web: `ThreadItem` gains `{ type: 'taskCard'; id: string; at: Date; task: Chat; item: ThreadItem }`. The old `taskApproval`/`taskGate` items and their note parsing go away. Answers use the existing commands (`answerQuestion`, `answerPermission`, `run.resolveGates`, hold actions, approval) with the child task's ids.
- Daemon protocol and record shapes unchanged.

## Out of scope

- Mirroring into a chat other than the task's owner chat. For example, tasks created by the General mirror into the General, not also into the project's Commander.
- Changing daemon commands, record schemas or the merge-queue cards.
- Push notifications.

## Acceptance criteria

- [ ] When a task's Pilot or crew agent asks a question (ask_human), the question card appears in the owner Commander chat on Mac and web, with a header naming the task and a link to it. Answering it there resolves it in the task too.
- [ ] A pending permission request raised in a task shows in the Commander chat and can be allowed or denied there.
- [ ] Gate, failure, loop-limit, approval (ready to merge) holds and open notices from a task each show as their normal card in the Commander chat and can be acted on there with the same effect as in the task chat.
- [ ] Resolving a card in either chat removes it from the live area of both, with no duplicate cards. The old note-anchored approval and gate cards no longer render separately.
- [ ] Cards from closed tasks and from tasks of other chats don't appear. Cards are grouped by task, oldest first.
- [ ] `needs-you` and `gate-decision` task reports post the silent note but don't wake the Commander. `failed` still wakes it.
- [ ] Commander/Pilot guide text says task cards reach the user directly, and the Commander no longer re-asks them.
- [ ] Unit tests cover building child task cards in Core (each item kind, resolved items excluded, closed tasks excluded) and in web `thread.ts`, plus the new wake policy. `swift test` for the touched SaturnCore suites, SaturnUI if touched, and `npm test` are green.
- [ ] Light and dark `scripts/render-view` screenshots of a Commander chat with mirrored question, gate and permission cards, and phone-width web screenshots of the same.

## Verification

Through the daemon or a demo fixture, create a task under a Commander chat. Raise an ask_human question, a permission request and a gate hold in it. Check that each shows in the Commander chat thread on Mac (render-view) and web (npm run screenshots/demo), and that answering from the Commander chat resolves it in the task and removes it from both. Confirm the Commander session is not woken for needs-you or gate reports.
