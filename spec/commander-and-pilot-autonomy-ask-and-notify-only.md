---
title: "Commander and Pilot autonomy: ask and notify only when blocked"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Rewrites the prompts and changes stall, merge report and failed-task routing; one builder because the changes overlap in the same engine files.", model: opus, model_reason: Engine behavior and escalation paths need the mid model.}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks for contradicting prompt rules, silent dead ends and weakened approval gates.", model: opus, model_reason: "Escalation logic is subtle, and a mistake could hide a stuck task."}
  - {role: qa-tester, name: QA Tester, reason: Runs the touched suites and the three end-to-end flows., skills: [qa-engineer], model: sonnet, model_reason: Well-scoped test runs.}
owner: ""
linked_runs: [188]
created: 2026-12-31
brief: "The Commander and Pilot plan and unblock work themselves. They ask only what they can't decide, handle merge waits silently, and bring a stuck task to the user only when the AI really can't fix it."
---

## Summary

The user finds that the Commander and Pilot ask too many unnecessary questions and report things they could handle. Their objective is to understand the task they received and get it done. Today the prompts push the other way: `crewPrompt` in Config/RoleDefinition.swift says to question the user about goal, scope, edge cases and acceptance criteria until nothing is left to guess, `commanderPrompt` step 1 repeats it, and an ad-hoc spawn_agent needs an explicit yes. Merge reports for resolved conflicts wake the Commander to tell the user (MergeQueue+Chat.swift `report`/`reportPrompt`), `stoppedPrompt` waits for the user to ask for a retry, failed-task updates don't tell the Commander to unblock the task (TaskReport.swift `chatOwnerPrompt`), and StallReporter raises a user-facing failure card for every silent worker without trying its Pilot first. Change the prompts and these engine paths so agents investigate, decide, state their assumptions and fix problems, and the user is reached only for a real decision or a true dead end. Paths are under Packages/SaturnCore/Sources/SaturnCore.

## Interfaces

- No daemon command, JSON shape or database migration changes are expected. If one turns out to be necessary, keep it backward compatible, mirror it in web/src/protocol.ts and call it out in the report.

## Out of scope

- Changing the grill level picker, its default, or any macOS or web UI
- Removing or weakening permission, push, spec or final approval gates
- Letting agents change or clean uncommitted work in the user's main checkout

## Acceptance criteria

- [ ] The Commander and Pilot prompts (`crewPrompt`, `commanderPrompt`, `pilotPrompt`, and `General.prompt` where it says the same) state the objective: understand the task and get it done. They look for answers in the code, docs, specs and chat history first, choose sensible defaults, and record assumptions in the spec or reply. The instruction to question the user until nothing is left to guess is gone.
- [ ] The prompts name when ask_human is right: a product decision with materially different outcomes that the code and conversation can't settle, a destructive or irreversible action, or access and credentials only the user has. Remaining questions are grouped in one ask_human call, not asked one decision at a time across turns.
- [ ] The Default and Low texts in `PlanGuide.grill` match this: Low goes ahead with stated assumptions, Default asks only when a wrong guess would build the wrong thing. High still asks about every doubt, and it takes precedence over the autonomy guidance.
- [ ] The Pilot may start crew agents it needs to finish or fix its task within the approved worker count without asking for another yes. The engine's existing refusal of plans beyond the approved workers is unchanged.
- [ ] Waiting on another merge is handled without the user: the prompts tell the Commander and Pilot to use depends_on, hold_merge or reorder_merge_queue themselves and not to message or ask the user about waits, queue order or merge conflicts.
- [ ] When the merge agent reports a conflict as resolved, Saturn posts the note but doesn't wake the Commander, so no reply or reply notification reaches the user. A needs_user report still wakes the Commander, which first tries to settle the question itself and asks the user only if it can't.
- [ ] When a merge agent stops without finishing, the Commander is told to look into it and retry through message_merge_agent on its own, and to tell the user only after its retries fail. The retries are bounded so this can't loop forever.
- [ ] When a task fails, the Commander's wake prompt tells it to read the task's chat, find the cause and get the task going again through message_task before telling the user. It involves the user only when it can't be fixed without them.
- [ ] A silent builder or checker that belongs to a run with a Pilot is reported to that Pilot first, with no failure card or notification for the user. A user-facing card is raised only if the worker is still silent after two Pilot nudges, or when there is no Pilot that can handle it, including when the stalled agent is the Pilot itself. A worker that produces output again resets the count.
- [ ] `pilotBrief`, `QuestionRelay`, the overseer guidance and the hold guides in AgentRuntime+Guides.swift tell the Pilot to try different fixes before escalating, and an escalation must say what was tried and what exactly is needed from the user. The existing two-attempt pilot limit still ends in a user card, so nothing hangs silently.
- [ ] Spec approval in Spec and Auto mode, final approvals, permission requests, git push approval, and the rule that specs and tasks start only when the user asks for work all behave as before.
- [ ] Tests cover the new prompt rules for each grill level, the silent resolved merge report, the bounded merge agent retry, the failed-task wake prompt, and stall routing: Pilot first, escalation after two nudges, no Pilot, a stalled Pilot, and reset on output. Tests that asserted the old behavior are updated.

## Verification

Run the suites the diff touches, each under `timeout`, including StallReporterTests, MergeAgentTests, TaskReportTests, PlanOptionsTests, RunEngineTests and AutoMergeEngineTests, then the full SaturnCore suite once. Using the fake claude flow, drive three cases end to end: a conflict that is resolved, a stalled builder and a failed task. Confirm that no user card or reply notification appears until the Pilot or Commander has run out of attempts. Read the final assembled Commander and Pilot prompts in full to check that no leftover sentence contradicts the new rules.
