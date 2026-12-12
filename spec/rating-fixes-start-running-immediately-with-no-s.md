---
title: "Rating fixes start running immediately, with no spec approval"
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "Make fix tasks Vibe and have their Pilot start the run without spec approval, plus tests", model: opus, model_reason: Touches task creation and the Pilot run pipeline in the engine}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks Spec-mode flows are untouched and fix tasks really start, model: sonnet, model_reason: Focused Core diff}
owner: ""
linked_runs: [127]
created: 2026-12-12
brief: "Starting fixes from the /rate-repo card, during onboarding or later, creates tasks that plan and build straight away. No spec needs approving first."
---

## Summary

`ChatSession.startFixChats` → `createFixTask` (Packages/SaturnCore/Sources/SaturnCore/Pipeline/ChatSession+Tasks.swift:102) inserts a task chat (status `.incoming`, no planMode) under the Commander chat and sends the fix prompt to its Pilot. The task's effective plan mode is Spec, so the Pilot drafts a spec and the task waits for the user to approve it before anything runs. The user wants accepted fixes to apply immediately; they already picked them on the card. Change: fix tasks are created in Vibe mode (`planMode = .vibe`, grill inherited from the parent or `.standard`). A Pilot in a Vibe task chat must not wait on spec approval. Its spec (draft_spec in the task chat) is auto-approved and the run starts at once, or the Pilot plans and starts the run directly, following the same path `createVibeTask` uses for Commander-created Vibe tasks. These tasks then merge without approval, as Vibe tasks do. Make sure the Pilot's planning instructions (`AgentRuntime+Guides.swift` `section(for:)`, applied to task chats) tell it this. Keep the parent link, so the rating card's "Started ↗" still opens the task and task reports still reach the Commander chat. Normal (non-fix) task chats and Spec-mode Commander flows are unchanged.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Clicking Start on one or more fixes in a repo-rating card creates one task per fix with `planMode == .vibe`, and its run starts (plan → build → checks…) without any spec card waiting for approval.
- [ ] The fix task's Pilot never ends up waiting on a user spec approval. If it calls draft_spec, the draft is auto-approved and the run starts.
- [ ] The rating card still shows Started ↗ linking to each task, starting the same fix twice reuses the existing task, and task reports still post to the parent Commander chat.
- [ ] Tasks created by the Commander in Spec mode, and other task chats, still require spec approval exactly as before.
- [ ] Unit and end-to-end tests in SaturnCore: startFixChats creates vibe tasks whose run starts with no pending spec approval, and a Spec-mode Commander task still waits for approval. Filtered SaturnCore suites stay green.

## Verification
