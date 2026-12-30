---
title: Even bigger planet on the project row
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: One-line frame change in CommanderRow.swift plus screenshots, model: sonnet, model_reason: Tiny UI tweak in one file}
  - {role: code-reviewer, name: Reviewer, reason: Checks the badge placement and row layout against the spec, model: sonnet, model_reason: Small diff to review}
owner: ""
linked_runs: [169]
created: 2026-12-30
brief: "Make the planet logo on the sidebar project row bigger, about the height of the name and location lines together."
---

## Summary

The user wants the Saturn planet in CommanderGlyph (Saturn/Views/MainWindow/Sidebar/CommanderRow.swift) larger. It is now SaturnMark(...).frame(width: 22, height: 22); raise it to 32x32 so it spans the two-line row (project name plus "Local"). Keep the corner badges (needs-you count, running count) anchored top-trailing and readable, keep the row's height and text alignment unchanged, and keep the green animated state when apps run.

## Interfaces

## Out of scope

- Changing the SaturnMark artwork or colours
- Other sidebar rows

## Acceptance criteria

- [ ] CommanderGlyph renders the planet at 32x32 points
- [ ] Corner badges still sit at the top-trailing corner of the planet and are not clipped
- [ ] The project row's name and location text stay aligned and the row does not grow taller than the larger glyph needs
- [ ] render-view screenshots of CommanderGlyph idle and running fixtures, light and dark, are attached
- [ ] Unsigned app build succeeds

## Verification

scripts/render-view --view CommanderGlyph in light and dark, plus a render of the sidebar project row if a fixture exists; unsigned xcodebuild succeeds.
