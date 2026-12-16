---
title: "Hide the owner's bottom live row while its activity list is running"
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: "Hides ThinkingRow in RequestChat.swift while the owner's activity line runs, plus fixture and screenshots", model: sonnet, model_reason: Small SwiftUI change in one view}
  - {role: developer, name: Web Dev, reason: "Hides the .typing row in Chat.tsx under the same rule, plus tests and screenshots", model: sonnet, model_reason: Small React change}
  - {role: code-reviewer, name: Reviewer, reason: Checks both clients apply the same rule and the bottom row still shows when needed, model: sonnet, model_reason: Tiny UI diff}
  - {role: qa-tester, name: QA, reason: "Runs web suites, the unsigned build and both screenshot sets", skills: [qa-engineer], model: sonnet, model_reason: Routine checks and screenshots}
owner: ""
linked_runs: [168]
created: 2026-12-16
brief: "When the Commander, General or Pilot is running a command, the chat shows only the grouped activity rows and their live row. The extra row at the bottom that repeats the same command is gone, on the Mac and on the web."
---

## Summary

In a Commander, General or Pilot chat, a running owner shows the same command twice. The first copy is in the thread's grouped activity line ("Ran tests" plus `ActivityLiveRow`, which has a spinner and the command). The second is in the owner's bottom live row below the thread: `ThinkingRow` in `Saturn/Views/Chat/RequestChat.swift` (shown while `isThinking`, rendered as "Bash <command> 11s"), and the `.typing` status row in `web/src/screens/Chat.tsx` (`currentActivity`). The user wants only the grouped one. New rule, the same on both clients: hide the owner's bottom live row while the thread has an activity line for the owner's agent (`line.agentId == owner session's agent id`) whose `isRunning` is true. In every other case the bottom row stays as today, so something still shows work going on: the owner is queued, thinking or writing a reply with no running activity line, or there is no activity line at all. Two builders split by area with no shared files. The macOS builder owns `Saturn/Views/Chat/RequestChat.swift`, plus fixtures in `tools/render-view` and the Mac tests. The web builder owns `web/src/screens/Chat.tsx`, plus its helpers and `web/test/`. They can't interfere. No SaturnCore or protocol change: `TaskActivityLine.agentId` and `isRunning` are already sent.

## Interfaces

- Shared rule: ownerHasRunningActivity = thread items contain an activity line with agentId == owner agent id and isRunning == true; when true, the bottom owner live row is not rendered
- macOS: RequestChat renders ThinkingRow only when isThinking && !ownerHasRunningActivity; FollowSignature keeps following the bottom as before
- web: Chat.tsx renders the `.typing` row only when activity && !ownerHasRunningActivity (a small exported helper so it can be unit-tested)
- No SaturnCore, daemon or protocol change

## Out of scope

- Changing the grouped activity rows or ActivityLiveRow
- The WorkerRoster rows for crew agents (already handled by listedAgentIds)
- The 'Queued' label on user messages (task 236 changes when messages queue)

## Acceptance criteria

- [ ] macOS: while the owner runs a command and its activity line is running, the chat shows the grouped rows with their live row, and no ThinkingRow below them
- [ ] macOS: while the owner is thinking or replying with no running activity line, or is queued, ThinkingRow still shows
- [ ] web: the same two cases hold for the `.typing` row
- [ ] Unit tests cover the helper on web, and the macOS condition through a test or a render-view fixture
- [ ] Screenshots: render-view light and dark of a Commander chat with a running activity line (single command row), and web phone width via `npm run screenshots`
- [ ] `npm test` and `npm run build` pass in web/, and the unsigned app build succeeds

## Verification

Add a render-view fixture with an owner whose activity line is running a Bash command, and check light and dark screenshots show the command once. On web, run npm test, npm run build and npm run screenshots, and check the phone-width shot shows the command once. Check that a thinking owner with no running line still shows the bottom row on both clients.
