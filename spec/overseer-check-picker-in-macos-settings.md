---
title: Overseer check picker in macOS settings
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Adds the settings picker, model: sonnet, model_reason: Small UI change}
  - {role: qa-tester, name: QA, reason: Builds and screenshots the setting, skills: [qa-engineer], model: sonnet, model_reason: "Small, well-scoped check"}
owner: ""
linked_runs: [134]
created: 2026-12-29
brief: "Add an 'Overseer check' interval picker next to Idle cleanup in the project's Workspaces settings."
---

Part of the roadmap “Pilot overseer heartbeat”.

## Summary

In Saturn/Views/Settings/WorkspacesSettingsView.swift, add an 'Overseer check' picker (Off, 5, 10, 15, 30, 60 min) bound to ProjectSettings.oversightMinutes and saved through the existing update(_:) → project.updateSettings path. Add the field to ProjectSettings in the same shape as the engine task if it isn't on main yet. The merge agent reconciles identical additions. Add a render-view fixture and attach light and dark screenshots.

## Interfaces

- Reads and writes ProjectSettings.oversightMinutes (Int, 0 = off)

## Out of scope

## Acceptance criteria

- [ ] The picker shows and saves the value. Off writes 0.
- [ ] Light and dark render-view screenshots attached.
- [ ] xcodegen and the unsigned build succeed.

## Verification
