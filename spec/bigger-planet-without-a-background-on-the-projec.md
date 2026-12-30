---
title: Bigger planet without a background on the project row
status: in-progress
version: 1
workers:
  - {role: developer, name: Sidebar Dev, reason: Resizes the glyph and removes its background, model: sonnet, model_reason: Two-line UI tweak}
owner: ""
linked_runs: [166]
created: 2026-12-30
brief: The planet icon on each sidebar project row gets bigger and loses its gray rounded background.
---

## Summary

In Saturn/Views/MainWindow/Sidebar/CommanderRow.swift, CommanderGlyph draws SaturnMark at 14×14 inside a 22×22 frame with a Tokens.fill rounded-rect background. Remove the background and enlarge the planet to fill the 22×22 slot (about 20–22pt), keeping the row's layout, the gray-still / space-green-animated states and the corner badges (count badges and dot) positioned on the planet's top-trailing corner without clipping.

## Interfaces

## Out of scope

- Any other sidebar change

## Acceptance criteria

- [ ] The planet has no background fill
- [ ] The planet is clearly larger (about 20–22pt) and the row height and text alignment are unchanged
- [ ] Idle gray and running space-green animated states still work
- [ ] The needs-you and running count badges and the status dot still sit on the top-trailing corner, unclipped
- [ ] Light and dark render-view screenshots of the row idle, running apps, and with a count badge are attached

## Verification

Unsigned app build and scripts/render-view screenshots of the project row in light and dark.
