---
title: Gate decisions in the Commander chat
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "TaskReport gate-decision state, RequestThread.taskGate, TaskGateState and Core tests in Packages/SaturnCore", model: opus, model_reason: Engine/report protocol work with run-state edge cases}
  - {role: developer, name: Mac App Dev, reason: "TaskGateCard live card and outcome row in Saturn/, wired into the Commander chat, with render-view screenshots", model: sonnet, model_reason: "Small UI task built against the frozen contract, a few files"}
  - {role: developer, name: Web Dev, reason: "Mirror the note parsing, taskGate thread item, card and run.resolveGates command in web/", model: sonnet, model_reason: "Client mirror of an existing pattern, about 5 files"}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews all three branches against the frozen contract and the criteria, model: opus, model_reason: Cross-area review that has to check protocol consistency}
  - {role: qa-tester, name: QA, reason: "Runs touched suites, unsigned build, screenshots and the daemon-level gate flow", model: sonnet, model_reason: Runs scripted suites and checks}
owner: ""
linked_runs: [115]
created: 2026-12-12
brief: "When a task's run stops at Gates waiting for a decision, the Commander chat shows a live gate card with the findings and Accept / Send back buttons, so you can decide without opening the task."
---

## Summary

Today a gate hold (a run at the Gates step with blocking findings) only posts a plain "needs you" note in the Commander chat, and the decision has to be made inside the task's chat. This change follows the merge-approval precedent (task 140, commit db74572). A gate hold now posts a task report note that carries the run and step ids. RequestThread turns that note into a live `.taskGate` item in main chats (Commander and General). The macOS app and Saturn Remote render it as a card showing the findings, with "Allow and continue" (accept) and "Ask for an alternative" (send back to the authors). Both buttons use the existing `run.resolveGates` command. Once the hold is resolved, here or in the task chat, the card collapses into an outcome row. The work splits into three builders that own separate files: Core owns SaturnCore, Mac owns new and edited files under `Saturn/` and `SaturnTests/`, and Web owns `web/`. The title format, the item id and the command are frozen below, so each builder tests against the contract on its own.

## Interfaces

- Task report note title for a gate hold: `task-report:<taskId>:gate-decision:<runId>:<runStepId>`. Add `TaskReportState.gateDecision = "gate-decision"`; its phrase is "needs your decision on gate findings" and `wakesCommander == true`. `TaskReport.report(taskId:facts:)` returns it with ids when `facts.hold?.reason == .gates`. `Title.parse` accepts the 5-part form for both `ready-to-merge` and `gate-decision`, and a new hold on a later gates step posts a new note. 3-part `needs-you` titles stay unchanged for every other hold.
- `TaskReport.Title.gate: (runId: Int64, stepId: Int64)?`, which is non-nil only for `gate-decision` with ids. The existing `approval` accessor stays limited to ready-to-merge.
- `RequestThread.Item.taskGate(taskId: Int64, runId: Int64, stepId: Int64)`, emitted right after such a note in main chats (`task.isMainChat`), with id `task-gate-<runId>-<stepId>`.
- `TaskGateState` in SaturnCore: `.waiting`, `.accepted` or `.sentBack`, computed by `TaskGateState.of(run:hold:timeline:stepId:)`. It is `.waiting` while the run is active and holds `.gates` on that runStepId. `.accepted` when that step's outcome continued the run, `.sentBack` when it routed back to the authors. When the run stopped without a decision, the state is `.sentBack` if it was sent back and otherwise `.accepted`, matching how `RunEngine.resolveGates` records it.
- Existing daemon command, unchanged: `run.resolveGates` with params `{ runID: number, proceed: boolean, note?: string, requestID?: number }`. `proceed: true` accepts, `proceed: false` sends back. Web adds `resolveGates(runID, proceed, requestID?)` to `web/src/commands.ts`.
- Web: `web/src/thread.ts` parses the same note title and adds the thread item `{ type: 'taskGate', id: 'task-gate-<runId>-<stepId>', at, gate: { taskId, runId, stepId } }` plus `taskGateState(run, steps, stepId): 'waiting' | 'accepted' | 'sentBack'`, mirroring Core.
- Mac: new `Saturn/Views/Chat/TaskGateCard.swift` (live card plus outcome row), wired in `RequestChat`/the thread row switch. The live card shows the hold message, the gate findings body, an Open task button and the two buttons, calling `workspace.resolveGates(run, proceed:)` from the task's own daemon workspace. The tint is the user-input colour (`Theme.warning`/need token, which task 184 is turning light blue), never danger red.

## Out of scope

- Tasks running on SSH hosts (remote task reports): they keep the plain needs-you note. Possible follow-up.
- Letting the Commander agent resolve gates on its own with a tool; the decision stays with the user.
- Changing gate semantics, findings or the task chat's own HoldCard.
- Forwarding other holds (step failed, loop limit, checks exhausted) as cards.
- The colour tokens themselves (task 184 owns them).

## Acceptance criteria

- [ ] When a task's run holds at Gates, its parent Commander chat gets one note titled `task-report:<taskId>:gate-decision:<runId>:<runStepId>`, and the Commander is woken with a task update saying it needs a gate decision.
- [ ] RequestThread for a main chat emits `.taskGate` right after that note. Non-main chats never emit it.
- [ ] In the macOS Commander chat the card shows the findings and both buttons. Clicking Allow and continue resumes the run past Gates. Clicking Ask for an alternative sends the run back to the builders with the findings, exactly as the task chat's HoldCard does.
- [ ] After the hold is resolved anywhere, the card in the Commander chat turns into an outcome row (Accepted or Sent back) with Open task, and its buttons are gone.
- [ ] A second gate hold later in the same run posts a new note and a new live card. The earlier card stays as an outcome row.
- [ ] Saturn Remote renders the same live card and outcome row at phone width, and its buttons send `run.resolveGates` with the right `proceed`.
- [ ] Ready-to-merge cards and every other task report behave exactly as before; existing TaskReport and TaskApproval tests stay green.
- [ ] The card uses the user-input tint, not the danger/red tint, in light and dark.
- [ ] New unit tests cover: title parse/format round-trip, report state for a gates hold, `.taskGate` emission, TaskGateState for waiting, accepted, sent back and run stopped, plus web thread parsing and the card's command dispatch.

## Verification

Core: run `timeout 900 swift test --package-path Packages/SaturnCore --filter 'TaskReport|TaskApproval|TaskGate|RequestThread'` and add an end-to-end test. It drives a fake run to a gates hold under a Commander-owned task, asserts the note and the `.taskGate` item, resolves through `run.resolveGates` (once with proceed true, once with false) and asserts the state and run routing. Mac: run `xcodegen generate` and the unsigned agent build, then `scripts/render-view` for TaskGateCard live and outcome, light and dark. Web: run `npm test` and `npm run build`, and take `npm run screenshots` of the live card and outcome row at phone width. QA combines the branches and exercises the flow through the daemon: set up a task whose gate fails, check that the Commander chat thread contains the card item, and resolve it from there.
