---
title: "Web: major task in task list and spec card"
status: in-progress
version: 1
workers:
  - {role: developer, name: Web Dev, reason: Builds the web nesting and spec card links, model: sonnet, model_reason: Well-scoped client UI}
  - {role: code-reviewer, name: Web Reviewer, reason: Reviews against the spec, model: sonnet, model_reason: Small UI diff}
  - {role: qa-tester, name: Web QA, reason: Runs the web suites and screenshots, skills: [qa-engineer], model: sonnet, model_reason: Standard UI QA}
owner: ""
linked_runs: [126]
created: 2026-12-28
brief: "Nest roadmap tasks under their major task in the web task list, and link the spec card to it with live status."
---

Part of the roadmap “Group roadmap tasks under a major task”.

## Summary

Owns web/src/components (ProjectRow, ThreadRow and the spec card component), web/src/chats.ts grouping and the web tests and screenshots. protocol.ts types come from engine-major.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The web task list nests tasks under their major task with combined status and progress, at phone width
- [ ] The spec card links to the major task and shows each task's live status
- [ ] npm test and npm run build pass; phone-width screenshots

## Verification
