---
title: Show the running command as the last activity row
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer Mac Activity, reason: "Adds ActivityLiveRow to the macOS activity rows, plus fixtures, tests and screenshots", model: sonnet, model_reason: Small SwiftUI change in one view file}
  - {role: developer, name: Developer Web Activity, reason: "Adds ActivityLiveRow to the web client's activity line, plus CSS, tests and screenshots", model: sonnet, model_reason: Small React change against an unchanged contract}
  - {role: code-reviewer, name: Reviewer, reason: Checks both branches against the shared live-row rule, model: sonnet, model_reason: Small UI diff}
  - {role: qa-tester, name: QA, reason: "Targeted suites, unsigned build, screenshots, and a daemon run with a long command", model: sonnet, model_reason: Targeted checks only}
owner: ""
linked_runs: [101]
created: 2026-12-11
brief: "While an agent is working, its activity list ends with a live row: a spinner and the command or file it's working on right now, or \"Working…\" while it thinks. The list no longer looks idle while a long command runs."
---

## Summary

Task 169 hid the live command line at the bottom of a task chat when the agent's activity list is visible. Now a running agent shows only grouped rows like "✕1 Ran 30 commands" and "✓ Read 1 file", and nothing shows that work is going on. The spinner only appears on a group when it has no failures, and the command itself is hidden until the group is expanded. The fix adds a live last row to an activity line whose `isRunning` is true. If the line has a tool with `isFinished == false`, the row shows a spinner and that tool's target (its command, path or pattern; if the target is empty, the tool name), on one line in monospace and truncated at the tail. If no tool is unfinished, it shows the spinner and "Working…". The row disappears when the line stops running. The daemon already sends `TaskActivityLine.isRunning` and `ActivityToolCall.isFinished`, so nothing changes in SaturnCore or the protocol. Two builders, split by area: the macOS app (`Saturn/Views/Chat/ActivityRows.swift`, plus fixtures and tests) and the web client (`web/src/screens/Chat.tsx`, `web/src/styles.css`, `web/test/`). They touch no shared files, so they can't interfere with each other.

## Interfaces

- Unchanged data contract, used by both clients: TaskActivityLine { isRunning: Bool, tools: [ActivityToolCall { id, name, target, isError, isFinished, actionKeys }] }
- Live row rule (both clients): show only when line.isRunning; current = last tool in line.tools with isFinished == false; label = current.target, or current.name if the target is empty, or "Working…" when there is no current tool; spinner on the left in the same 26pt status column as the group rows
- macOS: new `ActivityLiveRow(line:)` view in Saturn/Views/Chat/ActivityRows.swift, appended after the ForEach in ActivityLineRow; ProgressView().controlSize(.mini); label in 11.5pt monospaced, secondary text, lineLimit(1), truncationMode(.tail); accessibility label "Running <label>"
- Web: new `ActivityLiveRow({ line })` in web/src/screens/Chat.tsx rendered last inside ActivityLine; reuses the .activity-spinner; label in <code>, single line with ellipsis; aria-live="polite"
- render-view fixture: an ActivityLineRow with isRunning and one unfinished Bash tool, plus one running line with no unfinished tool

## Out of scope

- Daemon, SaturnCore or protocol changes
- Bringing back the bottom live command line under the roster that task 169 removed
- Changing how actions are grouped, or the ✕N / ✓ status icons
- Streaming command output in the row

## Acceptance criteria

- [ ] While an agent runs a command, its activity line ends with a spinner row that shows that command, on macOS and in the web client
- [ ] While a running agent has no unfinished tool (thinking between tools), the last row shows a spinner and "Working…"
- [ ] When the agent stops working, the live row disappears and the grouped rows look as before
- [ ] The live row shows even when an earlier group in the line has failures (✕N)
- [ ] Long commands are truncated to one line and the row never widens the layout, including at phone width on the web
- [ ] Activity lines that aren't running have no live row
- [ ] Unit tests cover the label rule (unfinished tool target, empty target falls back to the name, no unfinished tool gives "Working…", not running gives no row) on both clients; `npm test` and the SaturnUI and app tests touched stay green
- [ ] Screenshots: macOS light and dark via scripts/render-view, and the web at phone width via npm run screenshots, each showing a running line with the live row

## Verification

macOS: add the fixtures, run `scripts/render-view --view ActivityLineRow --out <dir>` in light and dark, run `xcodegen generate` and the unsigned agent build, then run the app unit tests for the new label logic. Web: run `npm test` and `npm run build`, add the running-line case to the screenshot fixtures and run `npm run screenshots` at phone width. End to end: on a test daemon, start a task whose builder runs a long `sleep 30` command. Confirm that `chat.activity` returns a line with `isRunning: true` and an unfinished Bash tool, and that both clients render the live row with that command and then drop it when the command finishes.
