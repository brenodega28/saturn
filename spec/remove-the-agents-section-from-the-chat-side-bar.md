---
title: Remove the Agents section from the chat side bar
status: in-progress
version: 1
workers:
  - {role: developer, name: App Dev, reason: Removes the section and its two now-unused views from one file and captures screenshots, model: sonnet, model_reason: "Tiny, one-file UI removal"}
  - {role: qa-tester, name: QA, reason: Builds unsigned and checks the before-and-after side bar renders, skills: [qa-engineer], model: sonnet, model_reason: Simple visual check}
owner: ""
linked_runs: [109]
created: 2026-12-12
brief: "The chat side bar's Project tab stops listing the project's agents (the \"Agents · Manage\" section). The project identity, stats and repository card stay, and the Agents page and the project overview's agent list are untouched."
---

## Summary

The right-hand chat side bar's Project tab (`ProjectPane` in Saturn/Views/MainWindow/Sidebar/ChatSideBarProjectPane.swift) shows ProjectIdentity, SideBarProjectStats, ProjectAgents and RepositoryCard. This change removes `ProjectAgents` from that pane. It also deletes the `ProjectAgents` and `DefinedAgentRow` structs, which nothing else uses (checked by grep). `definedAgents(in:)` stays because the Agents page, the project overview and the section nav still use it. The edit is limited to one file. It may touch the same file as the performance task's Views Dev, but in a different struct, so the merge agent can reconcile any conflict.

## Interfaces

- Removed: `ProjectAgents` and `DefinedAgentRow` views (Saturn/Views/MainWindow/Sidebar/ChatSideBarProjectPane.swift)

## Out of scope

- The Agents page (Saturn/Views/Agents), the project overview's Agents section, and the project section nav count
- The left sidebar and the web client

## Acceptance criteria

- [ ] The chat side bar's Project tab no longer shows an Agents heading, count, Manage link or agent rows
- [ ] Project identity, the four stat tiles and the Repository card still render in the same order, with the same spacing
- [ ] `ProjectAgents` and `DefinedAgentRow` no longer exist in the codebase; `definedAgents(in:)` and the Agents page are unchanged
- [ ] Light and dark render-view screenshots of the side bar's Project tab show the section gone and nothing else changed
- [ ] The unsigned agent build succeeds with no new warnings

## Verification

Run `xcodegen generate` and the unsigned agent build. Take before-and-after `scripts/render-view` screenshots of the chat side bar with the Project tab selected, in light and dark.
