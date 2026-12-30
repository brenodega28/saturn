---
title: Planet icon and running-apps card
status: in-progress
version: 1
workers:
  - {role: developer, name: App Dev, reason: "Builds the planet, the card and the Run controls rewiring", model: sonnet, model_reason: UI work against a merged contract}
  - {role: qa-tester, name: QA, reason: Exercises instances through the daemon and checks screenshots, skills: [qa-engineer], model: sonnet, model_reason: Well-scoped check}
owner: ""
linked_runs: [159]
created: 2026-12-30
brief: "The project icon becomes a planet that turns space green and animates while apps run, and the Commander chat gets a green card listing running apps with Stop buttons."
---

Part of the roadmap “Named app instances run by Orbit”.

## Summary

In the Mac app, switch the Run controls (DaemonWorkspace+AppRunner.swift, ChatSideBarProjectPane, ChatCard, CommandPalette) from the in-app AppRunner to Orbit instances via app.list, app.start, app.stop and app.logs and the app.instances event. Local projects only; SSH projects keep the current runner. Replace the sparkles icon in CommanderGlyph (CommanderRow.swift) with the Saturn mark from SaturnUI: gray and still when the project has no live instance, and a space-green tint with the boot-splash animation while any instance runs (reuse the shared animated mark from SaturnUI). The count badges keep working. Add a 'space green' token to the SaturnUI theme. Add a card styled exactly like BackgroundJobsRow (Saturn/Views/Chat/BackgroundJobsRow.swift) but space green, above the composer in the project's Commander chat. It reads 'Currently running 1 app' or 'Currently running N apps', and each row shows the instance name, branch, port link and a Stop button. It's hidden when nothing runs. Add render-view fixtures.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The project row shows a gray still planet when idle and a space-green animated planet while running.
- [ ] The card shows in the Commander chat with the correct count and per-instance Stop, and is hidden when idle.
- [ ] The Run controls start and stop Orbit instances.
- [ ] Light and dark render-view screenshots of both planet states and the card.
- [ ] The SaturnUI tests pass and the unsigned build succeeds.

## Verification
