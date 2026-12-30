---
title: Environment Variables page
status: in-progress
version: 1
workers:
  - {role: developer, name: Page Dev, reason: Builds the page and menu item, model: sonnet, model_reason: UI on a merged store}
  - {role: qa-tester, name: QA, reason: Runs the leak checks end to end and screenshots, skills: [qa-engineer], model: sonnet, model_reason: Well-scoped check}
owner: ""
linked_runs: [163]
created: 2026-12-30
brief: "Adds the project's Environment Variables page, opened from its right-click menu."
---

Part of the roadmap “Project environment variables kept from agents”.

## Summary

Add a project page in Saturn/Views listing EnvEntry rows: name, masked value with a reveal toggle, description, and add, edit and delete. Requested empty entries are highlighted with 'Requested by <agent>'. Reads and writes go directly through the SaturnCore ProjectEnvironment store (Keychain), then call env.touch. Add 'Environment Variables…' to ChatHistoryItems (the project right-click and ⋯ menu). Show a one-line note that agents on this Mac can't be fully isolated from running processes. Add render-view fixtures.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The menu item opens the page. Add, edit, delete and reveal work against the store.
- [ ] Requested entries are highlighted.
- [ ] Light and dark render-view screenshots, and the unsigned build succeeds.

## Verification
