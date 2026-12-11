---
title: Crew models are approved with the spec; remove plan approval from task chats
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "Opus: engine, protocol and removal work across SaturnCore, app and web that must land together", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Sonnet: reviews a mostly mechanical removal plus a small validation change", model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: "Sonnet: runs the spec → task → crew-model check end to end and takes screenshots", model: sonnet}
owner: ""
linked_runs: [83]
created: 2026-12-11
---

## Summary

Task 146 made every task's plan wait for the user's OK in the task chat, so the user could pick each crew member's model. That adds a second approval per task. Everything about a task, including the crew's models, should be approved once in the Commander chat, on the spec, before the task exists.

**Commander.** When drafting a spec, the Commander proposes each worker's model from the provider's crew pair, using the same rule: the cheaper model (Sonnet / Carbon) for small, well-scoped work (UI tweaks, docs, about 10 files or fewer), and the mid model (Opus / Neon) for engine, protocol or migration work. `draft_spec` already has a model per worker, shown in the review page's worker table. The Commander also gives a one-line reason for each.

**Approval.** Approving the spec approves those models.

**Pilot.** The Pilot's plan takes each builder's and each checker step's model from the approved spec. The engine fills them in when the plan omits them, and rejects a plan that uses a model the spec didn't approve. The run goes straight from plan to build with no hold.

**Removal.** All of the plan-approval code from 146 goes away:
- the `plan_approval` hold and chat request;
- the `approvePlan` and `revisePlanModels` daemon commands and their web mirror;
- the PlanCrewModels card and PlanApprovalCard in the app and Saturn Remote;
- the Pilot prompt's "waits for the user's OK" text;
- their fixtures, demo data and tests.

Unchanged from 146: Pilots run the mid model at medium effort, and the crew pair stays validated.

## Interfaces

- draft_spec worker `model` must be in `ModelCatalog.crewModels(for: provider of the Commander chat)` for builder and checker roles; a new optional `model_reason` per worker is shown in the review page's worker table and the spec card's quick view
- The Commander/General role prompt states the crew model rule (PlanModels.rule) and says models are approved with the spec
- SpecDocument workers' models are stored with the task, e.g. in the run brief or spec file. `AgentWorkflowDriver` fills each plan task's model from the spec's builders in order, and each checker step's model from the spec's checker workers by role (reviewer → review step, QA → qa step). It rejects a plan model the spec didn't approve, with an error listing the approved ones
- Removed: `HoldReason.planApproval` / the plan_approval ChatRequest kind, the `run.approvePlan` / `run.revisePlanModels` commands, `PlanCrewModels`, `PlanApprovalCard`, CREW_MODELS UI usage in web/src/thread.ts and Chat.tsx, the related render-view fixture, demo-daemon batch, screenshots step and tests. Old stored plan_approval rows decode harmlessly (treated as resolved)
- Pilot prompt: 'Crew models' section changed to 'use the models approved in the spec'

## Out of scope

- Changing Pilot model or effort
- Letting the user change models after the spec is approved (they ask the Commander to revise the spec before approving)
- Other holds (questions, final approval, failures)

## Acceptance criteria

- [ ] Approving a spec in the Commander chat starts a task whose run goes from plan to build with no hold and no approval card in the task chat
- [ ] Each crew agent's model (agent.model in the DB) equals the model its worker had in the approved spec; a test covers builders and review and qa checkers
- [ ] A Pilot plan that names a model the spec didn't approve is rejected with an error listing the approved models; a plan without models gets the spec's models
- [ ] draft_spec rejects a builder or checker model outside the Commander chat's provider crew pair, and the review page shows each worker's model and reason
- [ ] No plan-approval code remains: grep for planApproval, approvePlan, revisePlanModels, PlanCrewModels and PlanApprovalCard finds nothing outside migrations and old-row decoding
- [ ] Touched SaturnCore suites under timeout, web npm test and npm run build, and the unsigned xcodebuild pass; a light and dark render-view screenshot of the spec card worker table, plus a phone-width web screenshot, are attached

## Verification

On a dev daemon:
1. Draft a spec in a Commander chat with a Sonnet builder, a Sonnet reviewer and an Opus QA.
2. Approve the spec.
3. Check that the task's run moves plan → build with no hold.
4. Check that agent.model matches the spec for each crew member.
5. Make a fake Pilot submit Opus for the builder, and check that the plan is rejected.
6. Grep that the plan-approval code is removed.
7. Run the touched suites under timeout, the web tests and build, and the unsigned app build.
