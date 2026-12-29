---
title: "macOS: major task in sidebar and spec card"
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Builds the sidebar nesting and the spec card links, model: sonnet, model_reason: Well-scoped UI on a frozen contract}
  - {role: code-reviewer, name: Mac Reviewer, reason: Reviews against the spec, model: sonnet, model_reason: Small UI diff}
  - {role: qa-tester, name: Mac QA, reason: "Unsigned build, screenshots and a real roadmap through the daemon", skills: [qa-engineer], model: sonnet, model_reason: Standard UI QA}
owner: ""
linked_runs: [125]
created: 2026-12-28
brief: "Nest roadmap tasks under their major task in the sidebar, and make the roadmap spec card link to it with live task status."
---

Part of the roadmap “Group roadmap tasks under a major task”.

## Summary

Owns Saturn/Views/MainWindow/Sidebar (ProjectSectionView, SidebarGroups, SubtaskDisclosure and related) and the roadmap part of Saturn/Views/Chat/SpecCards.swift, plus render-view fixtures. Builds against the frozen contract. It waits for engine-major so it uses the real types; by then the v6 card task (221) touching SpecCards.swift should have merged, and the merge agent handles any overlap.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The major task row shows combined status, cost and N of M merged, and expands to its tasks with their own subtask lists
- [ ] Clicking the major task opens its Pilot chat
- [ ] The roadmap spec card links to the major task and shows each task's live status and stage
- [ ] Light and dark screenshots of the sidebar and spec card

## Verification
