---
title: "Show a task's merge approval card in the main Lead chat"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the note format, the thread item and the card in SaturnCore, the macOS app and Saturn Remote together", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the approval wiring, the outcome states and the web mirror against the spec", model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Drives real tasks to approval and approves from the Lead chat in the app and Saturn Remote, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [69]
created: 2026-12-10
---

## Summary

When a task reaches its final approval (the "You approve" / "You approve the pins" step before Finish merges and pushes), the main Lead chat gets only a "Task “…” is ready to merge — saturn://chat/<id>" note today. This change adds the same live approval card the task chat shows (ApprovalCard: title, details, pins summary, and the Approve and Request changes buttons) to the main Lead chat that owns the task, directly below that note. Its buttons act on the task's run through the existing approval commands, so you can merge from the Lead chat without opening the task.

**Card lifecycle.** The card is tied to one run and one approval step. While that step is waiting, the card is live. Once you resolve it, either here or in the task chat, the card stays in place and shows the outcome: "Approved · merged" (or "Approved · merge failed" with the error, if Finish fails), or "Changes requested". If the task later reaches approval again (a new round or a new run), a new note and a new card appear and the old card keeps its outcome. Archived Lead chats show the card too, since tasks still report into them.

**Data and scope.** The ready-to-merge report note records the run id and run step id of the approval, for example in the note title `task-report:<taskId>:ready-to-merge:<runId>:<stepId>` or a JSON field. Older notes without them keep the plain note. RequestThread emits a `.taskApproval` item after such a note, and both clients render it from live run, hold and timeline state. Saturn Remote gets the same card, using its existing approval commands.

**Workers.** One developer builds the daemon, macOS and web parts together, since they share one data shape. A reviewer and QA check the result. This change touches TaskReport.swift, RequestThread.swift, RequestChat.swift / HoldCards.swift, web/src/thread.ts and web/src/screens/Chat.tsx. Tasks 135, 136 and 138 are building in RequestThread.swift, RequestChat.swift, thread.ts and Chat.tsx right now, so start this one after they merge, or expect a rebase.

## Interfaces

- TaskReport: the ready-to-merge note carries the approval's runId and runStepId (title suffix or a JSON field); the developer states the exact format in the report. Old notes still parse
- SaturnCore RequestThread.Item: new `.taskApproval(taskId: Int64, runId: Int64, stepId: Int64)`, emitted right after a ready-to-merge report note in a main Lead chat (kind=chat)
- SaturnCore helper `TaskApprovalState.of(run:, hold:, timeline:, stepId:) -> .waiting | .approved(merged: Bool, error: String?) | .changesRequested`, unit tested
- macOS: `TaskApprovalCard` in the main Lead chat. While waiting it embeds ApprovalCard with the task's run, plus the task title and an 'Open task' link. Once resolved it shows a compact outcome row (✓ Approved · merged / ✗ Merge failed: … / ↩ Changes requested) in the existing done, stuck and idle colours
- Web: `TaskApprovalCard` in Chat.tsx with the same states, using the existing approval.* commands; the task link opens the task chat
- Protocol: no new commands. If the web client needs the run, hold or timeline of a child task it doesn't already receive, the payload change is mirrored in web/src/protocol.ts and called out in the report

## Out of scope

- Showing other hold cards (plan approval, gates, loop limit, failures) in the Lead chat
- Changing the approval card's own layout or the approve/merge behaviour
- Backfilling cards for ready-to-merge notes posted before this change
- Approving several tasks at once

## Acceptance criteria

- [ ] When a task reaches its final approval step, the main Lead chat shows the live approval card directly below the "ready to merge" note, with the same title, details and buttons as the task chat
- [ ] Approving from the Lead chat merges and pushes exactly as approving from the task chat does, and the task moves to Finished
- [ ] Requesting changes from the Lead chat routes back as it does from the task chat
- [ ] After the approval is resolved in either chat, both cards update without a reload, and the Lead chat card stays in place showing "Approved · merged", "Merge failed: …" or "Changes requested"
- [ ] A task that reaches approval twice shows two cards in the Lead chat; the first keeps its outcome and the second is live
- [ ] Archived Lead chats show the card for their tasks too
- [ ] Old ready-to-merge notes without run and step ids still render as plain notes with no error
- [ ] Saturn Remote shows the same card and outcome states at phone width, and its buttons work
- [ ] SaturnCore unit tests cover the note format round trip, the `.taskApproval` thread item and TaskApprovalState for waiting, approved, merge failed and changes requested; Vitest tests cover the web card states
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Run the SaturnCore suite, `xcodegen generate && xcodebuild -scheme Saturn build`, and `npm test` and `npm run build` in web/. Launch Saturn, approve a tiny spec on small-task in the pinned Lead chat, and let it reach "You approve". Check that the Lead chat shows the note and the live card below it. Approve it from the Lead chat and confirm that it merges, the task moves to Finished, and both cards show "Approved · merged". Run a second task to approval, request changes from the task chat, and check that the Lead chat card switches to "Changes requested". When it reaches approval again, check that a second live card appears. Open Saturn Remote at phone width and repeat an approve. Attach light and dark macOS screenshots of the live and resolved cards and phone-width web screenshots.
