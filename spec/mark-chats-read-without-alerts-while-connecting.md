---
title: Mark chats read without alerts while connecting
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer ReadMark, reason: Small app-side change in DaemonWorkspace plus a unit test, model: sonnet, model_reason: "Two files in the app, well scoped"}
  - {role: code-reviewer, name: Reviewer, reason: Checks the branch against the spec and that other actions still alert, model: sonnet, model_reason: Small diff}
  - {role: qa-tester, name: QA, reason: "Unsigned build, targeted tests, daemon-level check that the deferred mark lands", model: sonnet, model_reason: Targeted suites only}
owner: ""
linked_runs: [100]
created: 2026-12-11
brief: "Opening Saturn no longer shows a \"Couldn't mark the chat as read\" alert while a remote daemon such as macserver is still connecting. The app holds the read mark and sends it once the connection is up."
---

## Summary

At launch the app restores the open chat from the local replica, and `RequestChat` calls `workspace.markViewed(task)` straight away (`Saturn/Views/Chat/RequestChat.swift:21`). `markViewed` (`Saturn/DaemonWorkspace+ChatOwner.swift:118`) sends `ChatCommands.MarkViewed` through `connection.perform`, but the SSH connection to the remote daemon isn't up yet. `DaemonClient` throws "Not connected to the Saturn daemon on macserver.", and `perform` turns that error into a modal alert every time the app opens. Marking a chat read is a background housekeeping action, so it should never alert. The fix: while the workspace is disconnected, `markViewed` records the chat ID in a pending set instead of sending. When the connection comes up (`observeConnection` in `Saturn/DaemonWorkspace.swift`), the workspace sends one MarkViewed per pending chat and clears the set. A send that fails while connected is logged, not alerted. The web client already ignores these errors (`web/src/store.ts:150`), so only the macOS app changes. One small app-side task.

## Interfaces

- DaemonWorkspace.markViewed(_ chat: Chat): sends ChatCommands.MarkViewed when connected; otherwise adds the chat id to a pending set. Never calls onError/alerts.
- DaemonWorkspace: private pendingReadMarks: Set<Int64>, flushed in observeConnection's onChange when isConnected becomes true (one MarkViewed per id, then cleared).
- No daemon protocol change; chat.markViewed {chatID} unchanged; web/ untouched.

## Out of scope

- Changing the web client (it already swallows markViewed errors)
- Changing alert behaviour of any other connection.perform action
- Changing how or when the remote SSH connection is established

## Acceptance criteria

- [ ] Opening Saturn with a remote-daemon chat selected while that daemon is still connecting shows no alert
- [ ] A chat viewed while its daemon is disconnected is marked read on the daemon once the connection comes up (its unread state clears)
- [ ] A markViewed failure never produces a user-facing alert; it is logged instead
- [ ] Repeated views of the same chat while disconnected send only one MarkViewed after connecting
- [ ] Other connection.perform actions still alert on failure as before
- [ ] Unit test covers pending-then-flush and the no-alert path; SaturnCore and SaturnUI suites that touch this stay green; unsigned app build succeeds

## Verification

Add a unit test (with a fake or disconnected DaemonClient) showing that markViewed while disconnected doesn't call onError, and that the MarkViewed command is sent once after the state flips to connected. Run `xcodegen generate` and the unsigned agent build. Then exercise it through a real daemon: start a test saturnd, mark a chat viewed before the connection is up, then connect and confirm through the daemon that the chat's lastViewed/unread state updated. No UI layout changes, so no screenshots are needed beyond confirming the alert is gone.
