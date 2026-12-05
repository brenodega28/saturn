---
title: Left bar subtasks dropdown
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: macos-app-builder, name: macOS App Builder, reason: Builds SubtaskDisclosure/SubtaskRow in the sidebar and the status mapping with tests, model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the branch against the spec and the design, model: opus}
  - {role: qa-tester, name: QA Tester, reason: Runs the app with real workers and takes light/dark screenshots, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [53]
created: 2026-12-05
---

## Summary

Add the subtasks dropdown from the "Left bar v6" design (canvas page Left bar v6, artboards "Finished folded/opened") to the macOS sidebar. Under any chat row that has workers, a compact disclosure row reads "N subtasks · M done", with one small colour bar per subtask on the right. Clicking it expands an indented list (thin left rule, 36px inset) of the chat's subtasks. Each subtask row shows the worker's status glyph, its role robot face, the task title (one line, truncated) and a short status label in the status colour ("Running", "Reviewing", "Your call", "Queued", "Done", "Stuck", "Failed", "Stopped"). Clicking a subtask opens that agent's session. Subtasks are the chat's workers as `DaemonWorkspace.chatWorkers(_:in:)` returns them, and their status comes from the existing `WorkerState`. No daemon changes.

## Interfaces

- `SubtaskDisclosure` (new SwiftUI view, Saturn/Views/V5/): the 'N subtasks · M done' toggle row with status bars, plus the expanded `SubtaskRow` list
- `SubtaskStatus` (new, small pure mapping): WorkerState → short label, colour token, done flag; unit-tested
- `ChatRow` (Saturn/Views/V5/ChatSidebar.swift) and the Finished list host the disclosure under the row when the chat has workers
- Expanded state per chat persisted in `AppDefaults.store` (key `sidebar.subtasksOpen.<daemon>-<chatID>`), collapsed by default
- `public enum SubtaskStatus` in SaturnCore/Workflow: `of(_: WorkerState, isChecker: Bool)`, `label`, `isDone`, `static summary(total:done:) -> String`
- `SubtaskDisclosure(summary: ChatSummary)` and `SubtaskRow` in Saturn/Views/V5/SubtaskDisclosure.swift; status colours: running `Tokens.build`, reviewing `Tokens.review`, yourCall `Tokens.need`, stuck/failed `Tokens.stuck`, done `Tokens.done`, queued `Tokens.idle` (bar `Tokens.hair2`), stopped `Tokens.text3`; the glyph reuses `StageGlyph`
- `ChatRow` shows `SubtaskDisclosure` under the row, outside its context menu and combined accessibility element. The Finished list gets it through ChatRow; `ClosedChatRow` doesn't

## Out of scope

- Saturn Remote (web/) and the Mobile v6 design
- Showing planned-but-not-spawned plan tasks (plans aren't persisted for the app; subtasks = spawned workers)
- Other Left bar v6 differences (project filter, Finished panel, footer) that already exist
- Daemon or database changes

## Acceptance criteria

- [ ] A chat with ≥1 worker shows a disclosure row under its chat row reading '<N> subtask(s) · <M> done', with correct singular/plural
- [ ] The disclosure shows one 10×4pt bar per subtask in its status colour, with neutral fill for queued/idle
- [ ] Clicking the disclosure rotates its chevron and expands or collapses the subtask list. aria/accessibility exposes the expanded state
- [ ] Each expanded row shows the status glyph, the role robot face, the task title truncated to one line and the short status label in the status colour. Done tasks use the secondary text colour for the title
- [ ] Clicking a subtask row opens that agent's session (`openAgentSession`)
- [ ] Chats without workers show no disclosure. The rows' layout, selection, hover, context menu and rename behave as before
- [ ] Expanded state survives an app relaunch
- [ ] Light and dark mode both use existing Tokens. No hard-coded hex values outside Tokens
- [ ] Unit tests cover the WorkerState → label/colour/done mapping and the 'N subtasks · M done' label
- [ ] `swift test --package-path Packages/SaturnCore` and the app build pass

## Verification

Build with `xcodegen generate` and `xcodebuild -scheme Saturn build`, then launch Saturn. Run a chat with a workflow run that has at least two workers in different states. Check the disclosure label and bars, expand and collapse it, click a subtask to open its session, relaunch and confirm the expanded state persists, and confirm a chat with no workers shows nothing. Take screenshots of collapsed and expanded states in light and dark mode and compare them with the Left bar v6 artboards. Run the unit tests.
