---
title: Commander and General draft specs only when asked to build
status: in-progress
version: 1
workers:
  - {role: developer, name: Prompt Dev, reason: Rewrites the Commander and General prompt text and tool descriptions, model: sonnet, model_reason: Small text change in a few files}
  - {role: code-reviewer, name: Prompt Reviewer, reason: Checks no prompt still pushes unprompted drafting, model: sonnet, model_reason: "Small, focused diff"}
owner: ""
linked_runs: [165]
created: 2026-12-30
brief: "The Commander and the General stop drafting specs or creating tasks while the user is only discussing or asking questions. When an idea looks ready they ask \"Do you want me to create a spec?\" instead."
---

## Summary

The user finds the Commander too eager: while they discuss a feature or use it as a normal agent, it drafts a spec unprompted. Change the Commander and General prompts so that a spec or task starts only when the user asks for work to be done: an explicit request ("make a task", "draft a spec", "do it"), a plain build instruction ("Add X", "fix it"), which keeps today's behaviour, or a yes to the question. Discussion, brainstorming, questions and "what do you think about X" never get a spec or task unprompted. When the Commander or General is confident a discussed idea is ready, it ends with the question "Do you want me to create a spec?" and waits. Update every place the prompts push toward drafting: the role text in Config/RoleDefinition.swift (Commander and General), the planning-mode guides in Agents/AgentRuntime+Guides.swift (Spec, Vibe and Auto) and the draft_spec and create_task tool descriptions in Handoff/HandoffTool+Schemas.swift (for example "Draft a spec before proposing a run for any non-trivial request"). Keep the rule short and consistent everywhere. Pilots are unaffected.

## Interfaces

## Out of scope

- Any UI change
- Changing Auto mode's spec-vs-Vibe sizing rules

## Acceptance criteria

- [ ] The Commander and General prompts say a spec or task starts only on an explicit request, a plain build instruction or a yes to 'Do you want me to create a spec?'
- [ ] The prompts say discussion and questions never get a spec or task unprompted, and give the exact question to ask when an idea looks ready
- [ ] No remaining prompt or tool description tells the Commander or General to draft a spec for a non-trivial request without that request
- [ ] Pilot prompts are unchanged
- [ ] Prompt tests (for example AutoPlanModeTests) are updated or added to pin the rule; the filtered SaturnCore suites pass under timeout

## Verification

Grep the built prompts for the new rule and the question; run the filtered prompt and handoff suites under timeout.
