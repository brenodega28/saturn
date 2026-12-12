---
title: Show the General row on a fresh local daemon
status: in-progress
version: 1
workers:
  - {role: developer, name: App Dev, reason: Moves the General bootstrap trigger out of the empty Group and adds the unit test (2–3 files in Saturn/)., model: sonnet, model_reason: "Small, well-scoped SwiftUI fix."}
  - {role: qa-tester, name: QA, reason: Checks a fresh daemon gets its General created once and the sidebar screenshots., skills: [qa-engineer], model: sonnet, model_reason: Targeted checks on a small diff.}
owner: ""
linked_runs: [113]
created: 2026-12-12
brief: "The General row never shows because the code that creates the General chat only runs once the row is already showing. Move that trigger onto the sidebar, which always exists, so the General gets created and appears above Projects."
---

## Summary

Root cause: `GeneralRow.body` wraps its content in `Group { if let project = workspace.globalProject { CommanderRow… } }` and attaches `.task(id: workspace.isConnected) { await workspace.ensureGeneralChat() }` to that Group. A Group applies modifiers to its children, so when `globalProject` is nil the Group is empty and the task never runs. `ensureGeneralChat` is the only thing that creates the global project, so on a daemon that has never had a General nothing ever creates one and the row stays hidden.

Why only some machines show it: the user's app connects to this Mac (macserver) over SSH, so macserver is a remote workspace and `globalProject` is nil there by design. Their local daemon has never created a global project. macserver's own database does have one ("All projects", id 5), created by some other path earlier.

Fix: run `ensureGeneralChat` from a view that always exists (the ChatSidebar container, keyed on `model.local.isConnected`), or give GeneralRow a container that is always present. Also make the trigger logic unit-testable in SaturnTests.

## Interfaces

- GeneralRow: the `.task(id: workspace.isConnected)` that calls `ensureGeneralChat()` moves to a view that always renders (the ChatSidebar root, or a container in GeneralRow that is present even when `globalProject` is nil). No daemon or protocol changes.
- DaemonWorkspace.ensureGeneralChat(): unchanged guard (local, connected, `globalProject == nil`). It must also return early when the workspace is not connected or `needsDaemonUpgrade` is true, so it doesn't raise an alert during start-up.

## Out of scope

- Creating the global project on the daemon at startup (the General stays local-only, per the earlier one-General decision).
- Showing a General for remote or SSH workspaces.
- Fixing the stale v33 replica on macserver; nothing opens it.

## Acceptance criteria

- [ ] With a local daemon whose database has no `kind = 'global'` project, connecting the app creates it (the `ChatCommands.GeneralChat` command runs) and the General row appears above Projects without a relaunch.
- [ ] When the global project already exists, no extra GeneralChat command is sent and no duplicate project or chat is created.
- [ ] No 'Couldn’t open the General chat' alert appears while the local daemon is still connecting or needs an upgrade.
- [ ] A SaturnTests (or SaturnUI) unit test covers the trigger decision: it fires for a local, connected workspace with no global project and not for a remote workspace, a disconnected workspace or one that already has a global project.
- [ ] The unsigned agent build succeeds, and render-view screenshots of ChatSidebar in light and dark still show the General row when a fixture has a global project.

## Verification

Run `xcodegen generate` and the unsigned build, then the new unit test. End to end without a display: start `saturnd serve --data-dir <fresh tmp dir>`, send `chat.generalChat` the way the app's trigger does, and check that the database now has one `kind='global'` project and that a second send creates no duplicate. Do a code read to confirm the `.task` is no longer attached to a view that can be empty. Take render-view screenshots of the sidebar in light and dark.
