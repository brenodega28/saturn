---
title: Call the daemon Orbit everywhere users see it
status: in-progress
version: 1
workers:
  - {role: developer, name: Rename Dev, reason: "Renames user-facing strings across mac, core and web", model: sonnet, model_reason: Mechanical string changes}
  - {role: qa-tester, name: QA, reason: Runs the touched suites and screenshots, skills: [qa-engineer], model: sonnet, model_reason: Well-scoped check}
owner: ""
linked_runs: [139]
created: 2026-12-29
brief: "Every user-visible 'Saturn daemon' becomes 'Orbit' in the mac app, SaturnUI, SaturnCore messages and the web client."
---

Part of the roadmap “Orbit: rename, self-repair and Explorer logo”.

## Summary

Rename the daemon to 'Orbit' in all user-facing text. That covers Saturn/ (SaturnApp.swift ConnectingView and the failure view, LocalDaemon.swift errors, menus such as 'Stop Saturn daemon', settings and remote host cards), Packages/SaturnUI, user-facing strings in Packages/SaturnCore (errors, alerts, card and chat text shown to users) and web/src (App.tsx 'Connecting to Saturn' becomes 'Connecting to Orbit…', plus any other mention). Leave identifiers, the saturnd binary name, file paths, log names, the LaunchAgent label, protocol fields and agent prompts that refer to the saturnd binary as they are. Update tests and render-view fixtures. Report a grep of the remaining 'daemon'/'saturnd' hits and why each one stays.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Launch says 'Connecting to Orbit…', the failure screen says 'Saturn couldn’t reach Orbit', and the menu item says 'Stop Orbit'.
- [ ] The web loading text says 'Connecting to Orbit…'.
- [ ] A grep shows no user-facing 'daemon'/'saturnd' strings, and the remaining hits are listed and justified.
- [ ] SaturnCore (filtered, under timeout), SaturnUI and web npm test pass. The unsigned build succeeds. Light and dark screenshots of the splash and failure screen, plus a phone-width web screenshot.

## Verification
