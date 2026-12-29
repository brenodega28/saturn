---
title: Animated Saturn logo on Explorer mapping
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Swaps the icon for the shared animated logo, model: sonnet, model_reason: Small UI change}
  - {role: code-reviewer, name: Reviewer, reason: Checks the reuse and screenshots, model: sonnet, model_reason: Small diff}
owner: ""
linked_runs: [138]
created: 2026-12-29
brief: "The Explorer's 'Mapping the code' screen uses the animated Saturn logo from the boot splash."
---

Part of the roadmap “Orbit: rename, self-repair and Explorer logo”.

## Summary

In Saturn/Views/Explorer (the mapping or progress state in ExplorerLogic.swift and its view), replace the rotating-arrows icon with the animated Saturn logo from Packages/SaturnUI/Sources/SaturnUI/LaunchSplash.swift (SaturnMark plus its animation). If the animation is private to LaunchSplash, extract a public `AnimatedSaturnMark` view in SaturnUI and use it in both places. Keep the title, count, progress bar and Cancel button. Add or update a render-view fixture.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The mapping state shows the animated Saturn logo, and the boot splash still animates the same way.
- [ ] Light and dark render-view screenshots of the Explorer mapping state.
- [ ] SaturnUI tests and the unsigned build pass.

## Verification
