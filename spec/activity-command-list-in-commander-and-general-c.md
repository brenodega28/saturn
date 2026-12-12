---
title: "Activity command list in Commander and General chats, running command last"
status: in-progress
version: 1
workers:
  - {role: developer, name: Activity Dev, reason: "Lifts the isTask gates in the engine feed and Mac app, adds running-last ordering, and checks the web client", model: opus, model_reason: Engine feed and live streaming change}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the gates, ordering and the feed's change detection for chat-kind chats", model: sonnet, model_reason: Moderate diff}
  - {role: qa-tester, name: QA, reason: Runs the suites and takes Mac and web screenshots of a Commander chat with a running command, model: sonnet, model_reason: Targeted checks}
owner: ""
linked_runs: [145]
created: 2026-12-12
brief: "The Commander and General chats now show the same activity list as task chats (agent name, then \"Ran tests\", \"Ran 1 command\", and so on). Whatever is running right now always sits at the bottom of the list, on the Mac and in Saturn Remote."
---

## Summary

Task chats show each agent's tool use as activity rows (`TaskActivityLine`, built by `TaskActivity.lines` in Packages/SaturnCore/Sources/SaturnCore/Rendering/TaskActivity.swift and served by `TaskActivityFeed` as `chat.activity`). Commander and General chats (kind=chat, not tasks) get none of it, because of three gates. `TaskActivity.lines` (both overloads) and `TaskActivityFeed.lines` return [] unless `chat.isTask`. `TaskActivityFeed.changes` finds a chat only through `taskID(ofAgent:)`. The Mac app passes `activity: task.isTask ? connection.activity(taskId:) : []` (Saturn/DaemonWorkspace+ChatOwner.swift:304). Remove these gates so the Commander's and General's own transcripts produce activity lines in their chat, cut by the chat's messages the way task chats are, and stream live through the existing `chat.activity` event. Saturn Remote (web/src/thread.ts, store.ts) already accepts activity for any chat id; check it works for Commander and General chats. Ordering rule, for every chat kind: inside a line, finished actions keep their kind order, and any action that holds a still-running tool moves to the end of the actions list. The live row ("Working…" or the running command's target) is always the last row of the line. Do the sort in the engine (`TaskActivity.merged`/`line`) so both clients just render in order, and keep the live row last in the Mac `ActivityLineRow` and the web `ThreadRow`. Only the newest line of a working agent is running, and it renders at the bottom of the thread by its time. Agent activity rows for task cards shown in the Commander chat stay as they are.

## Interfaces

- `TaskActivity.lines(chat:messages:transcripts:)` and `lines(chat:cuts:transcripts:)` work for kind=chat (Commander/General) chats as well as tasks
- `TaskActivityFeed.lines(taskId:working:)` and `changes(working:)` cover Commander/General chats; same `chat.activity` event and `TaskActivityLine` JSON shape, no protocol change
- Engine ordering: in `TaskActivityLine.actions`, actions with an unfinished tool come after all finished ones; otherwise kind rank order is unchanged
- Mac: `DaemonWorkspace+ChatOwner` passes activity for every chat, not only `isTask`

## Out of scope

- Showing crew (builder/checker) activity inside the Commander chat
- Redesigning the activity row visuals
- Protocol changes

## Acceptance criteria

- [ ] A Commander chat on the Mac shows activity rows (the Commander's name, then grouped actions like Read files / Ran N commands) for the Commander's tool use between its messages
- [ ] The General chat shows the same on the Mac
- [ ] Saturn Remote shows the same rows live for Commander and General chats
- [ ] While an agent is running a command, that command's action row and the live row are the last rows of its activity line, below every finished action, on Mac and web
- [ ] Task (Pilot) chats keep their activity rows, now with the same running-last ordering
- [ ] SaturnCore unit tests cover activity lines for a kind=chat chat and the running-last ordering. Web tests cover the ordering and a Commander chat rendering activity. The filtered SaturnCore suites, `npm test` and `npm run build` pass
- [ ] Light/dark render-view screenshots of a Commander chat with a running line, and phone-width web screenshots

## Verification

Run the filtered SaturnCore suites (TaskActivity, TaskActivityFeed, RequestThread) under timeout. In web/, run `npm test`, `npm run build` and `npm run screenshots`. Do the unsigned Mac build and run render-view with a fixture of a Commander chat whose last line has a running Bash command after a finished Ran tests action. Check the running command is the bottom row.
