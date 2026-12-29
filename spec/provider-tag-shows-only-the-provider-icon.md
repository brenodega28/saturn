---
title: Provider tag shows only the provider icon
status: in-progress
version: 1
workers:
  - {role: developer, name: UI Dev, reason: Moves the marks into SaturnUI and swaps the badge on macOS and web, model: sonnet, model_reason: "Small, well-scoped UI change"}
  - {role: code-reviewer, name: UI Reviewer, reason: Checks the change against the brief and screenshots, model: sonnet, model_reason: Small UI diff}
owner: ""
linked_runs: [122]
created: 2026-12-28
brief: "The provider tag on task rows and the chat header shows only the provider's logo, the same icon as the model picker, with no capsule text."
---

## Summary

SaturnUI's ProviderBadge currently draws a tinted capsule with an SF Symbol (sparkle or arrow) and the provider name ("Claude", "Antigravity"). Change it to render only the provider's logo, using the same marks the model picker uses in Saturn/Views/ProviderIcon.swift: the terracotta Claude mark (ClaudeMark SVG path) and the Antigravity arch with its mesh gradient. Move those shapes from the app into SaturnUI (for example a ProviderMark view keyed by BadgeProvider) so ProviderBadge and the app's ProviderIcon share one implementation, and make ProviderIcon delegate to it. Keep the accessibility label ("Claude models") and a help tooltip with the provider name. Size it to fit the sidebar row where the capsule was (about 14pt). Call sites: ProjectSectionView.swift:265, ChatSideBarTaskPane.swift:118, ChatColumn.swift:54. Mirror the change in web/src/components/ProviderBadge.tsx so the web task list shows the same logo-only tag (inline SVG for both marks).

## Interfaces

## Out of scope

- Changing the model picker's look
- Adding new providers

## Acceptance criteria

- [ ] ProviderBadge renders only the provider logo (no text, no capsule), identical to the model picker icon
- [ ] ProviderIcon and ProviderBadge share the same mark implementation in SaturnUI; no duplicated path data
- [ ] Accessibility label and hover tooltip still name the provider
- [ ] Web ProviderBadge shows the same logo-only tag
- [ ] SaturnUI tests (ProviderBadgeTests updated), app build and web npm test/build pass
- [ ] render-view screenshots in light and dark of a sidebar task row and the chat header, plus a phone-width web screenshot

## Verification

Run swift test for SaturnUI, the unsigned app build and npm test/build in web. Take render-view screenshots of a task row with Claude and Antigravity providers in light and dark, and phone-width web screenshots.
