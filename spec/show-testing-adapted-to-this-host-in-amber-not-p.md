---
title: "Show \"Testing adapted to this host\" in amber, not pink"
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer, reason: "Adds the caution tokens, recolours the notice and takes light and dark screenshots", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the colours, the contrast and that nothing else changed", model: sonnet}
owner: ""
linked_runs: [66]
created: 2026-12-10
---

## Summary

The "Testing adapted to this host" notice (`ExpectationDowngradeNotice` in Saturn/Views/Project/HostCapabilitiesSection.swift) is drawn with the needs-you tokens (`Tokens.need`, `needBackground`, `needLine`). Those make it pink/red, which reads as an error or "needs you". The notice is only a caution, so it should be amber. SaturnUI has no amber token today, so this change adds a caution set to Tokens.swift: `caution`, `cautionBackground` and `cautionLine`, with dark and light values in the same style as the other status colours. The change then switches the notice's icon, title, fill and border to those tokens. Only this notice changes colour, and `Theme.warning` and every other use of `Tokens.need` keep their current pink. This is a two-file visual change, so one developer builds it and a reviewer checks it. It touches only Tokens.swift and HostCapabilitiesSection.swift, which no other open spec edits.

## Interfaces

- SaturnUI Tokens: `caution = Color.adaptive(dark: 0xFFB340, light: 0xC77700)` (or similar amber with AA contrast on both backgrounds), `cautionBackground` (about 0.08–0.10 alpha), `cautionLine` (about 0.35–0.4 alpha)
- ExpectationDowngradeNotice uses Tokens.caution for the label and icon, cautionBackground for the fill and cautionLine for the stroke

## Out of scope

- Changing Theme.warning or any other warning in the app
- Saturn Remote (web/), which doesn't show this notice
- Changing the notice's text or layout

## Acceptance criteria

- [ ] The "Testing adapted to this host" notice on spec cards and in the host capabilities section shows an amber/orange icon, title, border and tint in both light and dark mode
- [ ] The amber title text meets WCAG AA contrast against the card background in both modes
- [ ] No other view changes colour; needs-you badges and Theme.warning stay pink
- [ ] `xcodebuild -scheme Saturn build` and `swift test --package-path Packages/SaturnUI` pass
- [ ] Light and dark screenshots of a spec card that shows the notice are attached

## Verification

Build with `xcodegen generate && xcodebuild -scheme Saturn build` and launch Saturn. Open a chat whose spec card shows "Testing adapted to this host" (the Activity lines task's card shows it on this host). Check that the notice is amber in light and dark mode and that the needs-you markers elsewhere are still pink. Run the SaturnUI tests and attach light and dark screenshots.
