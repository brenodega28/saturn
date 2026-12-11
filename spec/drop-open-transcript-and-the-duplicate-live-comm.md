---
title: Drop Open transcript and the duplicate live command line
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer, reason: Removes the link on both clients and filters the roster, model: sonnet, model_reason: Small UI change across a handful of files}
  - {role: code-reviewer, name: Code reviewer, reason: Checks the roster filter keeps stuck controls and no dead props remain, model: sonnet, model_reason: Tiny diff}
  - {role: qa-tester, name: QA tester, reason: "Runs web tests and build, the unsigned app build and the screenshots", model: sonnet, model_reason: Routine checks and screenshots}
owner: ""
linked_runs: [99]
created: 2026-12-11
brief: "Agent activity lists in task chats lose their \"Open transcript\" link. A worker that already has an activity list in the chat no longer gets a second row at the bottom with its full live command."
---

## Summary

In a task chat, each agent's activity shows as a list of actions (`ActivityLineRow` on macOS, `ActivityLine` on web) ending in an "Open transcript" link. Below the thread, `WorkerRoster` also shows a live row per working agent with the full tool call, such as `Bash cd /Users/…/.crew/builder… | tail -8 && npm run build…`, which repeats what the list already shows. This removes the "Open transcript" link on macOS and web, along with the closure or prop that fed it. It also hides a worker's `WorkerActivityRow` when the thread already shows an activity list for that agent. Workers without an activity list keep their row, and a stuck worker keeps its Nudge, Restart and Stop controls even when it has a list. The Pilot's own ThinkingRow is unchanged.

## Interfaces

- `ActivityLineRow` (Saturn/Views/Chat/ActivityRows.swift): `openTranscript` parameter removed; the call site in RequestChat.swift is updated
- `WorkerRoster(chat:project:)` gets the set of agent ids that have an activity line in the thread (e.g. `listedAgentIds: Set<Int64>`) and skips their rows unless the worker is stuck. For a stuck worker it shows only `StuckControls`, without the command line
- web `ActivityLine({ line })`: `agentHref` prop and the `.activity-transcript` link and CSS are removed

## Out of scope

- Changing the activity list rows themselves
- The Pilot's ThinkingRow at the bottom
- Other ways to open an agent transcript (agents list, sidebar)

## Acceptance criteria

- [ ] No "Open transcript" text appears in task chat activity lists on macOS or web (grep finds none in Saturn/Views/Chat and web/src/screens)
- [ ] A working builder that has an activity list in the chat shows no bottom row with its live command
- [ ] A working agent with no activity list in the thread still shows its bottom row as today
- [ ] A stuck agent with an activity list still shows the No output / Nudge / Restart / Stop controls
- [ ] Existing activity and roster tests are updated, and a unit test covers the roster filter. Web tests pass and `npm run build` passes
- [ ] Screenshots: macOS light and dark of a task chat with an activity list and no duplicate bottom row (scripts/render-view, ActivityLineRow / chat fixture), web at phone width

## Verification

Run the SaturnUI and app-level tests that touch ActivityRows and WorkerRoster, plus `npm test` and `npm run build` in web/. Render ActivityLineRow and a task-chat fixture with one working builder that has an activity line and one without, in light and dark, and take web screenshots at phone width.
