---
title: "macOS: Explorer page"
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Builds the Explorer UI on fixtures, model: sonnet, model_reason: UI work on a frozen contract}
  - {role: code-reviewer, name: Mac Reviewer, reason: Checks the UI against the boards, model: sonnet, model_reason: UI review}
  - {role: qa-tester, name: Mac QA, reason: Unsigned build and screenshots of every state, skills: [qa-engineer], model: sonnet, model_reason: Standard UI QA}
owner: ""
linked_runs: [124]
created: 2026-12-28
brief: "Build the Explorer tab, graph, popup, details panel and full page from the v6 boards."
---

Part of the roadmap “Project Explorer v6”.

## Summary

Owns new files under Saturn/Views/Explorer plus the route and entry points (sidebar project row and project header) and render-view fixtures. Builds against the frozen contract with fixture data shaped like ExplorerSnapshotInfo (a Django part and a Next.js part), and wires up explorer.get/generate/cancel and LiveState.explorers through DaemonWorkspace.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Tab, part tabs, filters, search, graph with animated edges (reduce motion respected), zoom and fit, notes popup, details panel and full page match the boards
- [ ] Empty, generating (phase and N of M, Cancel), out-of-date and failed states
- [ ] Open file and Ask Commander work as frozen
- [ ] Light and dark render-view screenshots of every state

## Verification
