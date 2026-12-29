---
title: "macOS: background jobs row and sidebar badge"
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Builds the chat row and the sidebar badge, model: sonnet, model_reason: Small UI change against a frozen contract}
  - {role: code-reviewer, name: Mac Reviewer, reason: "Checks placement, states and accessibility", model: sonnet, model_reason: Small UI diff}
  - {role: qa-tester, name: Mac QA, reason: Builds and screenshots every state in light and dark, model: sonnet, model_reason: Runs builds and render-view}
owner: ""
linked_runs: [119]
created: 2026-12-28
brief: "Add the read-only live row at the bottom of chats and a count badge on the chat's sidebar row."
---

Part of the roadmap “Background jobs indicator”.

## Summary

Owns a new Saturn/Views/Chat/BackgroundJobsRow.swift, its placement in RequestChat.swift, the badge in Saturn/Views/MainWindow/Sidebar (CommanderRow, GeneralRow, task rows) and the render-view fixtures. Reads LiveAgent.backgroundJobs for the chat's agent from the frozen contract. Shows only for Commander, General and Pilot chats. Elapsed time updates through a TimelineView.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The collapsed row reads 'Running 1 background job' or 'Running N background jobs'. Expanded, it lists title, command and elapsed time for each job, with no actions.
- [ ] The sidebar badge shows the count, with the tooltip 'N background jobs running', and is hidden at zero.
- [ ] render-view fixtures (light and dark) for the row (collapsed, 1 job, 3 jobs) and the sidebar rows with a badge.

## Verification

xcodegen generate, the unsigned agent build, scripts/render-view for each new fixture.
