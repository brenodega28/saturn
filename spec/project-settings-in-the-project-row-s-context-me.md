---
title: "Project Settings in the project row's context menu"
status: in-progress
version: 1
workers:
  - {role: developer, name: UI Dev, reason: Adds one menu item in CommanderRow.swift., model: sonnet, model_reason: A one-file UI tweak.}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the order, the guard and the section opened.", model: sonnet, model_reason: A tiny diff.}
owner: ""
linked_runs: [134]
created: 2026-12-12
brief: "Right-clicking a project row in the sidebar shows a new \"Project Settings\" item right below \"New chat\", which opens that project's page on its Settings section."
---

## Summary

The project row's context menu is `ChatHistoryItems` in `Saturn/Views/MainWindow/Sidebar/CommanderRow.swift`. It is used by `ChatSidebar.swift:109` for project sections and by `CommanderRow` for the General. It starts with "New chat", then a divider and History. This task adds a "Project Settings" button directly after "New chat" that calls `workspace.openProject(project, section: .settings(.general))`. The button is shown only when the project has a project page (`CommanderRow.opensProjectPage(project)`, so not for the global/General project). Task 203 also edits `CommanderRow.swift`, but in the glyph code, not in `ChatHistoryItems`, so the two changes shouldn't touch the same lines.

## Interfaces

## Out of scope

- Saturn Remote (web has no project page or context menu).
- Other context menu items.

## Acceptance criteria

- [ ] Right-clicking a project row in the Mac sidebar shows "New chat", then "Project Settings", then the divider and History.
- [ ] Choosing Project Settings opens that project's page on its Settings section, on the right daemon for SSH projects.
- [ ] The General row's context menu has no Project Settings item.
- [ ] The unsigned Mac build compiles, and any existing SaturnUI or app tests that touch this pass.

## Verification

Build the app unsigned. Check `ChatHistoryItems` order and the guard by reading the code, and with a render-view fixture of the menu items if one is practical.
