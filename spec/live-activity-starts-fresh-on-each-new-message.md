---
title: Live activity starts fresh on each new message
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: Finds the turn-boundary bug and fixes it at the source, model: opus, model_reason: Engine debugging across the feed and clients}
  - {role: code-reviewer, name: Reviewer, reason: Checks the fix and that history lines stay intact, model: sonnet, model_reason: Focused diff}
owner: ""
linked_runs: [137]
created: 2026-12-29
brief: "After you send a message to the Commander or a Pilot, the live activity block under it shows only what the agent does for that message. For a while it currently shows the previous turn's \"Edited 2 files / Ran 8 commands…\"."
---

## Summary

When the user sends a new message to a Commander or Pilot chat, the live activity block ("Edited 2 files", "Ran tests", "Ran 8 commands", "Read 2 files", then "Working…") first shows the previous turn's actions. Only after a while does it reset to the new turn's actions. It must always show only the actions taken after the newest user message. Find where the cut happens and fix it at the source. Candidates: TaskActivityFeed in Packages/SaturnCore/Sources/SaturnCore/Daemon/TaskActivityFeed.swift and Rendering/TaskActivity.swift (how lines are grouped and where a turn boundary is cut); RequestThread.swift; the `chat.activity` command and its pushes in ChatCommands.swift and DaemonConnection.swift; and the clients' caches, Saturn/DaemonWorkspace+ChatOwner.swift, Saturn/Views/Chat/RequestChat.swift and the web store using CHAT_ACTIVITY. Likely causes: the boundary uses the agent's turn start, which is only recorded when the new turn's first event arrives, rather than the user message's time; or the daemon doesn't push a fresh empty activity when a user message is posted; or a client keeps the last lines until the next push. The fix should make the boundary the newest user message (or the turn start, whichever is later), and push or clear right away when the message is sent, so neither the macOS nor the web client shows the old lines. Lines from earlier turns stay in their own places in the history as today. If the protocol shape has to change, mirror it in web/src/protocol.ts. Otherwise leave web/ alone unless its cache has the same bug.

## Interfaces

## Out of scope

- Restyling the activity rows
- Changing how actions are grouped within a turn

## Acceptance criteria

- [ ] Right after a user message is posted, chat.activity for that chat (served and pushed) has no actions from before that message.
- [ ] The live block under a new message on macOS shows only 'Working…' or actions from the new turn, never the previous turn's summary. The web client behaves the same.
- [ ] Earlier turns' activity lines still show in their own positions in history.
- [ ] A regression unit test reproduces the old behaviour (previous-turn actions visible after a new user message) and passes with the fix. The touched SaturnCore suites pass under timeout, and `npm test` passes if web/ changes.
- [ ] The report names the root cause and any protocol change with exact JSON shapes.

## Verification

TaskActivityTests-style test: run a turn with tool calls, post a new user message, and assert the served and pushed activity is empty or contains only new-turn calls. Then add one tool call and assert only that shows.
