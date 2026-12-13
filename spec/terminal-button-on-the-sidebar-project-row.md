---
title: Terminal button on the sidebar project row
status: in-progress
version: 1
workers:
  - {role: developer, name: Sidebar Dev, reason: Adds the terminal button and the root-terminal navigation action, model: sonnet, model_reason: Small Mac UI change in 2–3 files}
  - {role: code-reviewer, name: Reviewer, reason: "Checks placement, the root directory and the remote handling", model: sonnet, model_reason: Small diff}
  - {role: qa-tester, name: QA, reason: Builds the app and screenshots the row, model: sonnet, model_reason: Targeted check}
owner: ""
linked_runs: [158]
created: 2026-12-13
brief: "Each project row in the Mac sidebar gets a terminal icon to the right of the open-project icon. It opens a new terminal page in that project's root folder, over SSH for remote projects."
---

## Summary

`ProjectRow` in Saturn/Views/MainWindow/Sidebar/ProjectSectionView.swift ends with the chevron and then the open-project button (`arrow.up.forward.square`, passed in as `openProject` from ChatSidebar.swift:103). Add a third button to the right of it, with SF Symbol `terminal` and the same 24×30 frame, styling and padding. Its help text and accessibility label are "Open a terminal in <name>". It opens a terminal page whose directory is the project root (`project.url.path`). Today `MainWindowNavigation.openTerminal(in:)` (line 241) picks the selected run target's folder, which can be a worktree, so add a root variant, for example `openTerminal(in:directory:)` or `openRootTerminal(in:)`, that opens `.terminal(project:directory: project.url.path)` with `unique: false`. Existing callers keep their current behaviour. Pass it in from ChatSidebar like `openProject`, and hide it for the global/General project the same way (`CommanderRow.opensProjectPage`). For SSH projects the terminal page must open on the remote host in that path, as terminal pages already do for remote projects. Check this and fix it if it doesn't. Mac only: Saturn Remote has no terminal pages.

## Interfaces

## Out of scope

- Saturn Remote (no terminal pages on the web)
- Changing the terminal page itself beyond what the remote root path needs

## Acceptance criteria

- [ ] Each non-global project row in the Mac sidebar shows a terminal icon immediately to the right of the open-project icon, styled like it
- [ ] Clicking it opens a new terminal page tab whose working directory is the project root, not a worktree
- [ ] For an SSH project, the terminal runs on that host in the project's root path
- [ ] The General row has no terminal icon
- [ ] The help text and accessibility label read 'Open a terminal in <project name>'
- [ ] Existing openTerminal callers (menus, shortcuts) behave as before
- [ ] The unsigned Mac build succeeds; light/dark render-view screenshots of the project row with the new icon

## Verification

Run xcodegen and the unsigned xcodebuild. Take render-view screenshots of the sidebar project row in light and dark. Add a unit or view-model test, if there is a seam, that the new action opens a .terminal page with directory == project.url.path.
