---
title: "Task Leads run on the provider's mid model and propose crew models"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "One builder: the catalog, plan validation, approval command and the app and web plan card share the protocol and must land together", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the branch against the spec, model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Runs the end-to-end flow on both providers and takes screenshots, model: sonnet}
owner: ""
linked_runs: [76]
created: 2026-12-10
---

## Summary

Builders on Opus make up 61% of agent cost, and nobody chooses their model on purpose. This change splits model choice by tier.

- **Main Lead chat:** you pick the model here, as today. Its provider (Claude or Antigravity) is all that carries down.
- **Task Lead:** every task Lead created from that chat runs on the provider's mid model at medium effort: Opus on Claude, Gemini 4 Neon (Medium) on Antigravity. It no longer copies the main chat's exact model.
- **Crew:** the task Lead proposes a model for each builder and checker: Opus or Sonnet on Claude, Neon or Carbon on Antigravity. The rule is the cheaper model for small, well-scoped work (UI tweaks, docs, about 10 files or fewer) and the mid model for engine, protocol or migration work.
- **Your OK:** the plan, with each worker's model and a one-line reason, waits for your OK in the task chat before any crew starts. You can accept it or change a worker's model, in the macOS app and in Saturn Remote.

The tier mapping lives in one place in SaturnCore (ModelCatalog). The Lead and tool prompts state the selection rule.

## Interfaces

- ModelCatalog.midModel(for: AgentProvider) -> String: opus on Claude, agy:gemini-4-neon-medium on Antigravity
- ModelCatalog.crewModels(for: AgentProvider) -> [String]: [opus, sonnet] on Claude, [agy:gemini-4-neon-medium, agy:gemini-4-carbon-medium] on Antigravity
- LeadChat+Tasks: a new task's leadModel = midModel(provider of the parent chat's leadModel), leadEffort = .medium
- submit_plan: each plan task / worker gains required `model` (must be in crewModels for the task's provider) and `modelReason` (one line)
- Plan approval: a submitted plan with workers goes to a 'Plan awaiting approval' state; new daemon commands `approvePlan {chatID, runID, models?: {workerName: model}}` and `revisePlanModels`, mirrored in web/src/protocol.ts with the exact JSON shapes in the report
- spawn_agent from a task Lead: a model outside crewModels(provider) is refused with a clear error; spawns made after plan approval use the approved model
- Plan card UI (app RequestChat + web): a model per worker with its reason, a per-worker model picker limited to crewModels, and an Approve button

## Out of scope

- Changing the main Lead chat's own model picker
- Per-task budgets (run.budgetUSD) and cost dashboards
- Mixing providers inside one task (a Claude task Lead with Antigravity crew)
- Changing models of tasks already running or created before this lands
- The tier rename (task 145); this change uses the current names and the rename picks it up

## Acceptance criteria

- [ ] A task created from a main chat on any Claude model (e.g. Sonnet or Fable) gets a task Lead running Opus at medium effort; from an Antigravity model it gets agy:gemini-4-neon-medium
- [ ] A task Lead's submit_plan without a model per worker, or with a model outside its provider's crew pair, is rejected with an error naming the allowed models
- [ ] After submit_plan the run waits; no builder or checker starts until the user approves the plan in the task chat
- [ ] The plan card shows each worker's proposed model and reason, lets the user switch a worker between the two crew models, and Approve starts the crew with the shown models (checked via agent.model in the DB)
- [ ] The same plan card and approval work in Saturn Remote at phone width
- [ ] The task Lead prompt states the rule: cheaper model for small, well-scoped tasks (UI tweaks, docs, about 10 files or fewer), mid model for engine, protocol or migrations
- [ ] Unit tests cover midModel/crewModels, task Lead model inheritance and plan validation; swift test for the touched SaturnCore suites, SaturnUI tests and web npm test pass
- [ ] Light and dark screenshots of the plan card (scripts/render-view) and a phone-width web screenshot are attached

## Verification

End to end on this Mac against a dev daemon:
1. Set the main chat to Sonnet, create a small UI task and confirm the task Lead's agent row is opus at medium.
2. Let it submit a plan, check that the plan card proposes Sonnet for the builder with a reason, and confirm no crew agent exists yet.
3. Switch one worker to Opus, approve, and check agent.model for each spawned worker.
4. Repeat steps 1–2 with an Antigravity model in the main chat, check for Neon Medium and Neon/Carbon proposals, and check that an Opus proposal is rejected.
5. Approve the same plan from Saturn Remote in `npm run demo`.

Run the touched SaturnCore suites, SaturnUI tests and web `npm test` with timeouts.
