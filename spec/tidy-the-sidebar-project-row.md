---
title: Tidy the sidebar project row
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Makes the sidebar row changes, model: sonnet, model_reason: Small UI tweak in a few files}
  - {role: qa-tester, name: QA, reason: Builds and checks the screenshots, skills: [qa-engineer], model: sonnet, model_reason: "Small, well-scoped check"}
owner: ""
linked_runs: [136]
created: 2026-12-29
brief: "The sidebar project row hides its chevron when there are no tasks, moves the project-page and terminal buttons into the right-click menu, and adds a ⋯ button that opens that menu."
---

## Summary

ProjectRow in Saturn/Views/MainWindow/Sidebar/ProjectSectionView.swift shows a collapse chevron, an "open project page" button (arrow.up.forward.square) and a terminal button on every project. Make three changes. (1) When the project has no rows (`!project.hasRows`: no tasks, drafts or merge entries), hide the chevron and render the section closed: no EmptyProjectHint "No active task · Chat with Commander" block, and ignore the stored open state. It still opens when forceOpen applies. When tasks appear, the chevron comes back and the section uses the stored or default open state as today. (2) Remove the project-page and terminal buttons from the row. Add "Open Project Page" and "Open Terminal" items to the project's right-click menu, ChatHistoryItems in Saturn/Views/MainWindow/Sidebar/CommanderRow.swift, which is attached in ChatSidebar.swift:120. Show them only for non-global projects (CommanderRow.opensProjectPage), calling workspace.openProject(project) and workspace.openRootTerminal(in: project). Put them near the top with a divider. Drop the now-unused openProject and openTerminal parameters through ProjectSectionView, ProjectRow, ChatSidebar.swift and the render-view fixtures. (3) Add a ⋯ button (SF Symbol `ellipsis`, same size and colour as the current icons) at the right end of the row. It opens a menu with exactly the same items as the right-click menu: a SwiftUI Menu whose content is ChatHistoryItems, with a borderless style and no menu indicator. Add help text and an accessibility label ("More actions for <name>"). The ⋯ button sits after the chevron at the far right edge. Keep the MergeBadge behaviour.

## Interfaces

## Out of scope

- Web client sidebar
- Changing the menu's other items

## Acceptance criteria

- [ ] A project with no tasks, drafts or merge entries shows no chevron and no expanded hint block. Clicking the row still opens the Commander.
- [ ] A project with tasks shows the chevron and expands and collapses as before.
- [ ] The row no longer has the project-page or terminal buttons. Right-clicking the project shows Open Project Page and Open Terminal for non-global projects, and both work.
- [ ] A ⋯ button at the row's right end opens a menu with the same items as the right-click menu.
- [ ] render-view light and dark screenshots of ProjectRow and the sidebar fixture show the empty and non-empty projects.
- [ ] xcodegen generate and the unsigned agent build succeed. SaturnUI or app tests touching the sidebar pass.

## Verification

Build unsigned and render the ProjectRow and sidebar fixtures in light and dark. Include a fixture with an empty project and one with tasks.
