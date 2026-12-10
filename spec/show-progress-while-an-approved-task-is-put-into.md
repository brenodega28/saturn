---
title: Show progress while an approved task is put into the merge queue
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "One builder: the progress state, the driver change and both cards share the protocol field; small, well-scoped change, so Sonnet", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the driver change (background memory update) and both cards, model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Runs a real approval end to end and screenshots each state, model: sonnet}
owner: ""
linked_runs: [80]
created: 2026-12-10
---

## Summary

Clicking "Approve & merge into main" leaves the card untouched for a long time. The approval runs Finish (`AgentWorkflowDriver.finish`), which does three things before the task even reaches the merge queue:
1. Prepares a delivery worktree: it creates the worktree, merges every builder branch into it and runs the project setup script.
2. Commits the spec into that worktree.
3. Runs `memoryUpdater.updateMemories(after:)`, an agent call that can take minutes.

Meanwhile the card gives no sign anything is happening.

**Progress on the card.** As soon as the approval is sent, the card switches to a progress state with a spinner and the current step:
- "Preparing the delivery branch…"
- "Updating project memory…"
- "Adding to the merge queue…"
- then "Queued to merge (#n)", which links to the Merge queue card

On failure it shows the error inline and brings the buttons back. The same progress shows on the mirrored approval card in the main Lead chat and in Saturn Remote. Double clicks do nothing while it's in progress.

**Faster queueing.** The memory update moves out of the critical path. It runs after the task is queued (or merged), in the background, so a slow memory update no longer delays queueing.

## Interfaces

- SaturnCore: a `FinishProgress` phase (preparingDelivery, updatingMemory, queueing, queued(position), failed(message)) stored per run, e.g. in run.engineState or a LiveState `finishProgress: {runId: {phase, position?, error?}}`, updated by `AgentWorkflowDriver.finish` at each stage. Mirrored in web/src/protocol.ts with the exact JSON shape in the report
- AgentWorkflowDriver.finish: `memoryUpdater?.updateMemories(after:)` runs in a detached Task after enqueue/merge/push instead of being awaited before the result
- App: ApprovalCard (HoldCards.swift) and the main-chat merge approval card show a spinner plus the phase text after Approve, disable both buttons, and show the error with the buttons restored on failure
- Web: the approval card in screens/Chat.tsx (and its main-chat mirror) shows the same states

## Out of scope

- Making the delivery worktree itself faster (setup script, branch merges)
- Changing merge queue processing or the Merge queue card
- Progress for Request changes

## Acceptance criteria

- [ ] Within 1 s of clicking Approve & merge, the card shows a spinner with 'Preparing the delivery branch…', and both buttons are disabled
- [ ] The phase text moves through preparing, memory (if it's still on the critical path), queueing and 'Queued to merge (#n)', with n matching the item's merge-queue position
- [ ] Memory update no longer blocks queueing: a test with a slow fake memory updater shows the run queued before the updater finishes, and memories still get updated afterwards
- [ ] If Finish fails (e.g. delivery conflict), the card shows the error text and the Approve and Request changes buttons return
- [ ] The mirrored approval card in the main Lead chat and Saturn Remote's card show the same progress, at phone width on the web
- [ ] Unit tests cover the phase transitions and the background memory update; touched SaturnCore suites (under timeout), web npm test and npm run build pass, and the unsigned xcodebuild succeeds
- [ ] render-view light and dark screenshots of the card in the 'Preparing…' and 'Queued to merge (#2)' states, plus a phone-width web screenshot, are attached

## Verification

On a dev daemon, run a small-task workflow to its approve step:
1. Approve it and time how long the card takes to show progress and to reach "Queued".
2. Check the order of the phases on the card.
3. Force a delivery conflict and confirm the error appears and the buttons come back.
4. Repeat the approval from Saturn Remote in `npm run demo`.
5. Run the unit tests for the phase transitions and the background memory update under timeout.
