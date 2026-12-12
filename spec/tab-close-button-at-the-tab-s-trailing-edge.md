---
title: "Tab close button at the tab's trailing edge"
status: in-progress
version: 1
workers:
  - {role: developer, name: Developer Tabs, reason: "One-line layout fix in PageTab, plus fixture and screenshots", model: sonnet, model_reason: Tiny SwiftUI change}
  - {role: code-reviewer, name: Reviewer, reason: Checks layout and hit areas, model: sonnet, model_reason: Tiny diff}
  - {role: qa-tester, name: QA, reason: Unsigned build and light/dark screenshots, model: sonnet, model_reason: Targeted checks only}
owner: ""
linked_runs: [105]
created: 2026-12-12
brief: "The × on each top tab sits at the right end of the tab, not right after the title."
---

## Summary

In `Saturn/Views/V5/PageTabStrip.swift`, `PageTab` lays out the title button and the close button in an `HStack(spacing: 4)`, inside `.frame(maxWidth: 250, alignment: .leading)`. When the tab is wider than its content, the content hugs the leading side, so the × lands right after the title. The fix lets the title button take the remaining width (`.frame(maxWidth: .infinity, alignment: .leading)` on its label, or a `Spacer(minLength: 0)` before the close button), so the × is pinned to the trailing padding. The whole widened area stays clickable to focus the tab. Long titles still truncate before the ×. It's one file plus a render-view fixture and screenshots.

## Interfaces

- PageTab layout only: title area fills the remaining width, close button pinned at the trailing edge (6pt trailing padding unchanged)

## Out of scope

- Tab widths, the tab strip layout, drag and drop or the new-page button
- The web client (it has no tab strip)

## Acceptance criteria

- [ ] On a tab wider than its title, the × sits at the tab's trailing edge for active and inactive tabs
- [ ] A long title truncates with … before the × and never overlaps it
- [ ] Clicking anywhere between the title and the × focuses the tab; clicking × closes it
- [ ] Screenshots of PageTabStrip in light and dark via scripts/render-view, with a short and a long title; the unsigned app build succeeds

## Verification

Add or adjust a render-view fixture for PageTabStrip with a short-title tab and a long-title tab, render it in light and dark, and check where the × sits. Run `xcodegen generate` and the unsigned agent build.
