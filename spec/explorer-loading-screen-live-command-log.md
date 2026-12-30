---
title: "Explorer loading screen: live command log"
status: in-progress
version: 1
workers:
  - {role: developer, name: Explorer Dev, reason: "Streams the agent's tool calls and builds the box", model: opus, model_reason: Process output streaming in the engine}
  - {role: code-reviewer, name: Reviewer, reason: Checks parsing robustness and the screen, model: sonnet, model_reason: Focused diff}
owner: ""
linked_runs: [143]
created: 2026-12-30
brief: "The Explorer's loading screen gets a box at the bottom that streams the commands and tools the mapping agent runs, so you can monitor it."
---

## Summary

ExplorerModel (Packages/SaturnCore/Sources/SaturnCore/Explorer/ExplorerModel.swift) runs `claude -p --output-format text`. Switch it to `--output-format stream-json --verbose` and parse tool_use events as they arrive into ExplorerActivity {at, tool, detail}. The detail is the Bash command, the file path for Read, Edit and Write, or the pattern for Grep and Glob, trimmed to one line. Keep decoding the final result text as the reply exactly as today. Feed the activity through ExplorerGenerator's progress into LiveExplorerRun.recent (last 50, throttled, decodeIfPresent with default []). In Saturn/Views/Explorer, below the animated logo, progress and Cancel button on the loading screen, add a fixed-height monospaced box. It lists recent activity (tool tag plus detail), newest at the bottom, auto-scrolls, is selectable, and shows a muted 'Waiting for the first command…' when it's empty. Add render-view fixtures with sample activity.

## Interfaces

- LiveExplorerRun.recent: [ExplorerActivity] (default [], decodeIfPresent)
- ExplorerActivity {at: Date, tool: String, detail: String}

## Out of scope

- An Explorer screen in the web client
- Changing what the Explorer generates

## Acceptance criteria

- [ ] Unit tests with canned stream-json output show tool calls parsed into ExplorerActivity and the final reply decoded as before. A malformed line is skipped.
- [ ] LiveExplorerRun.recent holds at most 50 entries, and old JSON without the field decodes.
- [ ] The loading screen shows the live command box under the animated logo, auto-scrolling, with an empty state.
- [ ] Light and dark render-view screenshots of the loading state with activity and when empty.
- [ ] The touched SaturnCore suites (filtered, under timeout) pass. xcodegen and the unsigned build succeed.

## Verification

Run the filtered SaturnCore Explorer tests, the unsigned build and render-view screenshots of the loading state.
