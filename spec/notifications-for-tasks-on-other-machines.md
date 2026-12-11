---
title: Notifications for tasks on other machines
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer, reason: Reproduces both bugs with a fake remote daemon and fixes the notification feed, model: opus, model_reason: Ordering and replication timing in the engine need careful reasoning}
  - {role: code-reviewer, name: Code reviewer, reason: Checks the fix against the spec and looks for flooding or duplicate notifications, model: sonnet, model_reason: "Small, focused diff to review"}
  - {role: qa-tester, name: QA tester, reason: Runs the targeted suites and the two-daemon end-to-end check, model: sonnet, model_reason: "Running suites and checks, well scoped"}
owner: ""
linked_runs: [96]
created: 2026-12-11
brief: "Tasks running on another machine notify you as reliably as tasks on this Mac. Two bugs are fixed: a turn-end signal that arrives before its message, and clock differences between machines."
---

## Summary

The macOS app posts notifications from each daemon's replica through `ChatNotificationFeed`, but tasks on remote daemons (over SSH) often don't notify. Two likely causes from reading the code. (1) `.chatTurnEnded(taskId)` reaches the app over the live socket before the replica has applied the change batch holding the agent's reply. `chatTurnEnded` then reads the old reply, marks it as considered, and the real reply is never notified. (2) `launchedAt` comes from the app's clock, but it filters `createdAt` and `endedAt`, which the remote daemon writes with its own clock, so a skew between machines drops rows as "older than launch". The fix: keep a pending turn-end per task and settle it when the replica catches up (or when a message newer than the considered one arrives). Replace the wall-clock cutoff with a per-daemon baseline: ids and run ends already present in the replica when the feed starts or reconnects count as seen, and anything after that is new. The developer must first reproduce both bugs in tests with a fake remote daemon (`DaemonClient` + replica, as the existing daemon tests do), confirm the cause, and fix any other cause they find on the way. This task owns `ChatNotificationFeed.swift` and the notification wiring in `Saturn/DaemonWorkspace+Requests.swift` / `DaemonWorkspace.swift`. It doesn't touch plan usage, so it can't collide with the plan-limit alerts task.

## Interfaces

- `ChatNotificationFeed`: drops the wall-clock `launchedAt` filter in favour of a baseline of ids/run ends present at start or reconnect; `chatTurnEnded(taskId:)` defers until the replica holds a reply newer than the last considered one (bounded wait, e.g. up to 30 s, then gives up)
- `ChatNotificationFeed.rebaseline()` called by `DaemonWorkspace` when a remote connection (re)connects, so a replica catch-up after an outage doesn't flood old notifications
- No daemon protocol change expected; if one turns out to be needed, mirror it in `web/src/protocol.ts` and state the command/JSON shape in the report

## Out of scope

- Plan-limit alerts (separate task)
- Notifications in the web client for chat events
- Changing which events notify or the notification preferences UI

## Acceptance criteria

- [ ] A test with a fake remote daemon reproduces the missed notification when `chatTurnEnded` arrives before the replica has the reply, and passes after the fix: exactly one notification for the reply
- [ ] A test where the remote daemon's clock runs 10 minutes behind the app still notifies new messages, failed/succeeded runs and final replies
- [ ] Reconnecting to a remote daemon after an outage does not re-notify messages or runs that were in the replica before the disconnect; ones that arrived during the outage notify once (at most the latest per task)
- [ ] Notifications from remote tasks carry the machine name in the subtitle (existing `projectLabel` format) and open the right chat on that daemon when clicked
- [ ] Local-daemon notification behaviour is unchanged: the existing ChatNotificationFeed tests stay green
- [ ] Unit tests cover the turn-end deferral timeout and the baseline logic

## Verification

Run the ChatNotificationFeed and daemon/replica SaturnCore suites under timeout, including the new fake-remote tests for event-before-replica ordering, clock skew and reconnect. Then run an end-to-end check with two local daemons (one acting as remote through a separate --data-dir and the remote transport the tests use): drive a task to a turn end and a run failure on the 'remote' one, and assert the app-side feed emits the expected notifications. Build the unsigned app.
