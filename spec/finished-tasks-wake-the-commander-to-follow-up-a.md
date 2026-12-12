---
title: Finished tasks wake the Commander to follow up and tell the user
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Changes TaskReport wake rules, the finished prompt and the Commander and General role prompts in SaturnCore", model: opus, model_reason: Engine behaviour change in the task reporting pipeline}
  - {role: code-reviewer, name: Reviewer, reason: "Checks for double wakes, the remote path and the prompt wording", model: sonnet, model_reason: Small diff}
  - {role: qa-tester, name: QA, reason: Runs the targeted SaturnCore suites end to end, model: sonnet, model_reason: Targeted suite run}
owner: ""
linked_runs: [139]
created: 2026-12-12
brief: "When a task finishes, Saturn now wakes the chat that created it (a project Commander or the General) instead of posting a silent note. That chat checks the task and the merge queue, starts or asks about any follow-up, and always tells the user in a line or two."
---

## Summary

The user wants every Commander, not only this one, to act when a task finishes: check whether anything must happen next, or at least tell the user. Today `TaskReportState.wakesCommander` (Packages/SaturnCore/Sources/SaturnCore/Pipeline/TaskReport.swift) is true only for `.failed`, and `wakesCommanderForRemoteTask` is false for `.finished`. A finished task therefore only leaves a silent note that the Commander sees on the user's next message. Change both so `.finished` wakes the parent chat (local and remote tasks). Give `chatOwnerPrompt` a finished-specific instruction: read the task's chat with read_chat, check the merge queue, decide whether a follow-up is needed (a new task, a merge problem, a question for the user via ask_human), and always end with a short message to the user saying the task finished and what, if anything, happens next. Update the Commander's "4. Monitor" paragraph in `RoleDefinition.commanderPrompt` (Packages/SaturnCore/Sources/SaturnCore/Config/RoleDefinition.swift) to say finished tasks wake it and what to do. Make the same change in the General's prompt wherever it describes task monitoring, because the General also creates tasks. readyToMerge and needsYou keep their current wake behaviour. `pendingTaskUpdatesNote` already skips notes whose report woke the Commander, so a finished note must not show up again as a pending update.

## Interfaces

## Out of scope

- UI changes in the Mac app or web client
- Changing wake behaviour for readyToMerge, needsYou or gateDecision
- Auto-closing or resolving finished tasks

## Acceptance criteria

- [ ] `TaskReportState.finished.wakesCommander` and `.finished.wakesCommanderForRemoteTask` are true; other states are unchanged
- [ ] When a local task reaches finished, its parent chat (project Commander or General) is woken with a prompt that tells it to check the task and the merge queue, handle any follow-up, and always tell the user briefly
- [ ] A remote (SSH) task reaching finished wakes its parent Commander the same way
- [ ] A finished note that woke the Commander is not repeated in `pendingTaskUpdatesNote` on the user's next message
- [ ] The Commander prompt's Monitor step, and the General prompt's matching text, say finished tasks wake them and they must follow up and notify the user
- [ ] A task that is re-reported as finished does not wake the Commander twice. The existing lastReported dedupe still holds, and a test covers it
- [ ] Unit tests in SaturnCore cover the new wake behaviour and the prompt text; the TaskReport/ChatSession/Roles suites pass under timeout

## Verification

Run the filtered SaturnCore suites for TaskReport, ChatSession, RemoteTaskReports and roles under timeout. Add a test that drives a task to finished and asserts that the parent Commander session received the finished prompt exactly once and that pendingTaskUpdatesNote leaves the note out.
