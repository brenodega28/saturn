---
title: Project name in the Commander row opens the project page
status: in-progress
version: 1
workers:
  - {role: developer, name: App Dev, reason: Splits the title into its own button in CommanderRow.swift; one file plus a fixture or test if needed, model: sonnet, model_reason: "Small, well-scoped SwiftUI tweak"}
  - {role: qa-tester, name: QA, reason: "Builds unsigned, renders the sidebar in light and dark, and checks the click targets against the criteria", skills: [qa-engineer], model: sonnet, model_reason: Small UI check}
owner: ""
linked_runs: [107]
created: 2026-12-12
brief: "In the sidebar's Commander row, clicking the project name opens that project's page. Clicking anywhere else on the row still opens the Commander chat, and the chevron still opens earlier chats."
---

## Summary

Today the whole Commander row in the sidebar (Saturn/Views/MainWindow/Sidebar/CommanderRow.swift) is one button that opens the project's main Commander chat. The project name will become its own click target that calls `workspace.openProject(project)`, which shows the project's overview page. The glyph, the subtitle and the empty space keep opening the Commander chat. The chevron's history popover and the context menu don't change. The General row reuses CommanderRow with the title "General" and the global project, which has no project page, so its title keeps opening the General chat.

## Interfaces

- CommanderRowLabel gains an optional `openTitle: (() -> Void)?`. When it is set, the title Text is a separate plain button: pointer/hover affordance, `.help("Open project page")`, accessibility label "Open \(title) project page". CommanderRow passes `{ workspace.openProject(project) }` for non-global projects and nil when `project.isGlobal`.

## Out of scope

- The web client's sidebar or fleet rows
- Changing what the rest of the row, the chevron or the context menu does
- Any daemon or protocol change

## Acceptance criteria

- [ ] Clicking the project name in a project's Commander row selects that project and opens its project page (overview section)
- [ ] Clicking the glyph, the subtitle, the badge text or the empty row space still opens the project's Commander chat
- [ ] The chevron still opens the earlier-chats popover, and the right-click context menu is unchanged
- [ ] Clicking the General row's title still opens the General chat, not a project page
- [ ] The name's click target covers only the title text, not the full row width
- [ ] Light and dark render-view screenshots of the sidebar look the same as before, apart from any hover affordance
- [ ] The unsigned agent build succeeds

## Verification

Run `xcodegen generate`, then the unsigned agent build. Take `scripts/render-view` screenshots of the sidebar (CommanderRow/ProjectSectionView) in light and dark. Add a unit or view-level test where practical: CommanderRow should pass openTitle for a regular project and nil for the global project.
