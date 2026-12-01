---
title: Agent profiles replace built-in Builder and Checker
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: builder, name: Builder 1, reason: "One task: the core helper, spawn refusal, prompt/schema text, the app list filter and tests are tightly coupled", model: opus}
  - {role: checker, name: QA, reason: Runs both test suites and exercises spawn refusal and the Agents page on the merged work, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [46]
created: 2026-12-01
---

## Summary

After onboarding, the Agents page keeps showing the built-in Builder and Checker next to the new profiles (Django Builder, React Builder, Code Reviewer, QA Engineer), and the Lead can still start a plain builder or checker. When a project has at least one profile of a kind, that profile replaces the built-in agent of the same kind. The built-in is hidden from the Agents page and the chat sidebar. The Lead is told to use the profiles, and spawn_agent refuses a plain `builder`/`checker` while a profile of that kind exists. The Lead always stays. A project with no profiles of a kind behaves exactly as it does today.

## Interfaces

- SaturnCore: `ProjectConfig.replacedKinds: Set<AgentKind>` (or equivalent helper): the built-in kinds that have at least one agent profile; never contains `.lead`
- Saturn app: `DefinedAgent.list(_:)` leaves out built-in roles whose kind is in `replacedKinds` (used by AgentsView and the ChatSideBarView agent rows)
- AgentRuntime `agentProfilesGuide`: when profiles replace a kind, says plainly that plain `builder`/`checker` can't be started and the Lead must pass a `profile` instead
- AgentWorkflowDriver spawn resolution: a spawn_agent request with `agent: builder|checker` and no `profile` throws `HandoffError.notAllowed` when that kind is replaced, listing the profile ids of that kind to use instead
- spawn_agent tool schema/description: the `agent` enum and the text only offer kinds that aren't replaced (if both kinds are replaced, `profile` is required)

## Out of scope

- Workflow steps that name `agent: builder`/`checker` (e.g. the stock feature-delivery build/qa steps) keep working; workflow resolution is not changed
- Deleting or rewriting built-in role definitions, role_models preferences or the New agent sheet
- Plan task validation in submit_plan
- Re-running onboarding or removing older profiles

## Acceptance criteria

- [ ] With builder and checker profiles defined, the Agents page shows Lead plus the profiles only, with no Builder or Checker card
- [ ] With only checker profiles defined, Builder is still shown and Checker is hidden (and the same the other way round)
- [ ] With no profiles, the page still shows Lead, Builder and Checker in that order
- [ ] The chat sidebar agent list follows the same rule
- [ ] With builder profiles defined, the Lead's spawn_agent with `agent: builder` and no profile is refused with a message naming the builder profile ids; `profile: django-builder` still works
- [ ] The Lead's system prompt says which built-in kinds the profiles replace
- [ ] A workflow step with `agent: builder` still runs when builder profiles exist
- [ ] New/updated unit tests cover DefinedAgent.list, the spawn refusal and the prompt guide; `swift test` in Packages/SaturnCore and the app's SaturnTests pass

## Verification

Run `swift test` in Packages/SaturnCore and the SaturnTests target via xcodebuild. Add tests in DefinedAgentTests (mixed, checker-only, none) and in SaturnCore for spawn resolution with and without a matching profile, plus agentProfilesGuide text. Then open a project that has onboarding profiles and check the Agents page shows only Lead plus the profiles.
