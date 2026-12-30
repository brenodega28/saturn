---
title: Refuse re-drafting a spec that already became a task
status: in-progress
version: 1
workers:
  - {role: developer, name: Spec Dev, reason: "Adds the guard, the approval note and tests in SaturnCore", model: opus, model_reason: Engine change around the task-creation flow}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the guard can't block legitimate re-drafts", model: sonnet, model_reason: Small focused diff}
owner: ""
linked_runs: [144]
created: 2026-12-30
brief: "Once you approve a spec, the Commander can no longer re-draft it into a new spec card. It is told which task the spec became and how to change that task. The Commander is also told right away when you approve a spec."
---

## Summary

Approving a spec creates its task and retireDraft (Packages/SaturnCore/Sources/SaturnCore/Pipeline/ChatSession+Tasks.swift) deletes the draft file and its page. A later draft_spec with the same draft_id (draftSpec in Packages/SaturnCore/Sources/SaturnCore/Specs/AgentRunDriver+Specs.swift) finds no file, so it writes a fresh v1 and posts a new spec card. The user then sees the approved spec proposed again. Fix: in draftSpec, before writing, check whether a specDraft chat message for this chat and draft_id has status started (set by markSpecDraftStarted, which matches on json_extract(text,'$.draftId'); a nil draft_id matches ''). If it has, refuse with HandoffError.notAllowed: "The spec “<title>” (draft <id>) was approved and became task <N> “<title>”. Don't re-draft it: change that work with message_task, or create a follow-up task with a new draft_id." Find the task id from the created task (it's linked through runId or the task's source draft; add a lookup if needed, for example by recording the created task id when the draft is marked started). For a roadmap, name the major task. Also, when the user approves a spec in a Commander chat, post a silent note to that chat ("The user approved the spec “<title>” (draft <id>); it is now task <N>. Don't re-draft it."), so the Commander's next turn knows. Keep the existing done and active-run guards. Re-drafting a draft the user denied or hasn't approved still works as today.

## Interfaces

- draft_spec refuses a draft_id whose spec already started a task, naming the task id
- A silent note is posted to the Commander chat on spec approval

## Out of scope

- Changing how approval creates tasks
- UI changes to spec cards
- Web client changes (no protocol change)

## Acceptance criteria

- [ ] Unit test: approve a draft (single task), then draft_spec with the same draft_id. The call is refused, the message names the created task's id and title, and no new specDraft message is inserted.
- [ ] Same test for a roadmap draft names the major task.
- [ ] Re-drafting an unapproved or denied draft still increments the version as before (existing tests stay green).
- [ ] Approving a spec in a Commander chat posts a silent note there naming the new task.
- [ ] The filtered SaturnCore suites for Specs and Tasks pass under timeout, and the unsigned app build succeeds.

## Verification

Run the filtered SaturnCore tests for spec drafting and task creation under timeout, plus the unsigned build.
