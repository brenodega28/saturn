---
title: Agents tab on the computer page
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Builds the tab and rows against the frozen contract, model: sonnet, model_reason: "Small, well-scoped UI work"}
  - {role: qa-tester, name: Mac QA, reason: "Builds the app, renders every state and checks it against the spec", model: sonnet, model_reason: UI checks}
owner: ""
linked_runs: [167]
created: 2026-12-30
brief: The computer page gets Overview and Agents tabs; the Agents tab lists each agent CLI with its version and an Update button.
---

Part of the roadmap “Agents tab with CLI updates on the computer page”.

## Summary

Split MachinePageView into two tabs: Overview (current content, unchanged) and Agents. The Agents tab calls agentCLIs.list on open, listens for the agentCLIs event and shows one row per provider: provider icon, name, installed version, status ('Up to date', 'Update available: X → Y', 'Updating…', or the error), an Update button enabled only when updateAvailable and not updating, and a Check Again button that calls agentCLIs.check. It works for this Mac and SSH computers through the existing per-machine daemon client. Build against the frozen contract with a stubbed client until the engine task merges. Add render-view fixtures for each state.

## Interfaces

- AgentCLI JSON: {provider: "claude"|"antigravity", name: String, installedVersion: String?, latestVersion: String?, updateAvailable: Bool, state: "idle"|"checking"|"updating"|"failed", error: String?, checkedAt: Date?}
- daemon command agentCLIs.list {} -> {agents: [AgentCLI]}
- daemon command agentCLIs.check {} -> {agents: [AgentCLI]}
- daemon command agentCLIs.update {provider} -> {agent: AgentCLI}
- DaemonEvent.agentCLIs(agents: [AgentCLI]) with coding key "agentCLIs"

## Out of scope

- SaturnCore changes beyond what the engine task adds
- Web UI

## Acceptance criteria

- [ ] The computer page shows Overview and Agents tabs and Overview is unchanged
- [ ] Rows show the four states correctly and Update is enabled only when an update is available
- [ ] Clicking Update sends agentCLIs.update and the row follows the event to the new version
- [ ] Light and dark render-view screenshots of every state are attached

## Verification

SaturnUI tests if touched, the unsigned app build and render-view screenshots in light and dark.
