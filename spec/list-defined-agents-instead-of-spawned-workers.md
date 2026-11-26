---
title: List defined agents instead of spawned workers
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: lead, name: Lead, reason: Plans the change and reviews the branch, model: opus}
  - {role: builder, name: Builder 1, reason: "One task: definedAgents helper, the three views, nav count and removing the grouping code — they share one helper so can't be split", model: opus}
  - {role: checker, name: QA, reason: Builds and tests the app end to end, skills: [qa-engineer], model: opus}
owner: ""
linked_runs: [42]
created: 2026-11-26
---

## Summary

The right bar's Project tab Agents section, the project Overview's Agents strip and the project Agents page currently group spawned agent sessions by type, with instance counts and a "Show all N" list of every worker. Replace all three with the project's defined agents: the built-in roles (ProjectConfig.roles: Lead, Builder, Checker) followed by the named agent profiles from .saturn/agents (ProjectConfig.agents), including ones never spawned. Spawned workers no longer appear on these surfaces at all — no instance counts, no expanders, no per-instance cards. Agent sessions stay reachable through their chats, as today.

## Interfaces

- DefinedAgent (view-layer value): id, name, kind: AgentKind, model, description, skills, appearance (RoleAppearance from the role, or from the profile's kind's built-in role), isProfile
- DaemonWorkspace.definedAgents(in: Project) -> [DefinedAgent] — config.roles in AgentKind order (Lead first), then config.agents sorted by name; replaces agentTypes(in:)
- Saturn/Views/V5/ChatSideBarView.swift ProjectAgents: one row per defined agent (avatar, name, model, one-line description or kind); header count = number of defined agents; Manage opens the Agents page; ProjectAgentTypeRow and ProjectAgentRow removed
- Saturn/Views/Project/ProjectOverview.swift AgentsStrip: one avatar per defined agent, no count badge or status dot; header detail becomes "N agents"; clicking an avatar or Manage opens the Agents page
- Saturn/Views/Agents/AgentsView.swift: grid of one card per defined agent (avatar, name, kind badge for profiles, model, description, skills chips); remove the All/Working/Needs you/Idle filters, type filter bar, AgentTypeCard, AgentCard and per-instance expanders; keep New agent and Pause all (Pause all only while something runs); empty state only when there are no defined agents (never, with built-ins), so it simply always renders the grid
- Saturn/Views/Project/ProjectSectionNav.swift: Agents count = definedAgents count
- Remove now-unused AgentTypeGroup.swift, DaemonWorkspace+AgentTypes.swift (agentTypeFilter, openAgentType) and agentTypeFilters state, plus their test; keep AgentControls, PinButton, AgentStatusPill, Chip and anything else still used elsewhere

## Out of scope

- The chat tab's Workers section in the right bar (per-chat workers stay per instance)
- Editing or creating agent profiles from these surfaces
- Linking spawned agents back to the profile they came from, or showing live status per definition
- Changing Settings › Roles, or how agents are spawned, archived or deleted
- Daemon / SaturnCore data model changes

## Acceptance criteria

- [ ] In a project with no .saturn/agents profiles and many spawned leads/builders/checkers, the right bar Project tab lists exactly Lead, Builder, Checker — no counts, no Show all, no instances
- [ ] Adding a profile file under .saturn/agents makes it appear on all three surfaces after the config reloads, even if it was never spawned
- [ ] Overview Agents strip shows one avatar per defined agent with no count badge; header reads "N agents"
- [ ] Agents page shows one card per defined agent and no spawned-agent cards, filters or expanders; New agent still works
- [ ] Project section nav Agents count equals the number of defined agents
- [ ] No spawned worker appears on any of the three surfaces; the chat tab's Workers section is unchanged
- [ ] Unused grouping code (AgentTypeGroup, agentTypes, agentTypeFilter) is deleted; a unit test covers definedAgents ordering (built-ins in kind order, then profiles by name)
- [ ] xcodebuild build and the test suite pass
- [ ] SwiftUI style: no superfluous comments, short descriptive names

## Verification

Build Saturn, open a project with several chats/runs (many spawned leads and builders): the right bar Project tab, Overview strip and Agents page each list only Lead, Builder, Checker. Add a test profile under .saturn/agents and confirm it appears on all three, then remove it. Confirm the chat tab Workers section still lists per-chat workers. Run the unit tests.
