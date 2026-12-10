---
title: Use the real Claude mark in the model switcher
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer 1, reason: "One small app change: a shape swap plus a tiny path parser", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the icon against the reference and the review screenshots, model: sonnet}
owner: ""
linked_runs: [78]
created: 2026-12-10
---

## Summary

`Saturn/Views/ProviderIcon.swift` draws the Claude icon by hand as `ClaudeStarburstShape`: 12 evenly spaced rays alternating long and short around a round hub. The real Claude mark is an irregular starburst with no hub, so the switcher's icon looks wrong. The colour is already right (#D97757).

The fix replaces that shape with the official mark's vector path, taken from the simple-icons `claude` SVG (CC0) or Anthropic's brand kit. A small helper parses the SVG path data into a SwiftUI `Shape`, scaled into the icon's square, keeping the #D97757 fill. The Antigravity icon is not changed.

## Interfaces

- `ClaudeMarkShape: Shape` replaces `ClaudeStarburstShape` in `Saturn/Views/ProviderIcon.swift`. It is built from the official SVG path data, through a small `SVGPath` parser (M/L/C/Q/Z, absolute and relative, plus H/V/S if the path uses them), placed in SaturnUI or in the app if only it uses it

## Out of scope

- The Antigravity icon
- Adding provider icons to Saturn Remote
- Changing the model picker layout

## Acceptance criteria

- [ ] The Claude icon in the model picker button (14 pt), the provider list (18 pt) and the search results (15 pt) matches the official Claude mark's silhouette, filled #D97757, centred and not clipped
- [ ] The path data comes from a cited source (simple-icons `claude` or Anthropic's brand assets), named in a one-line comment
- [ ] A unit test checks that the SVG path parser builds a non-empty path whose bounds fit in the target rect
- [ ] Light and dark `scripts/render-view` screenshots of ProviderIcon at 14, 15 and 18 pt and of the model picker popover are attached, next to the old icon for comparison
- [ ] The unsigned xcodebuild and the SaturnUI tests pass

## Verification

1. Render ProviderIcon for claude-code and the ModelPickerPopover with `scripts/render-view` in light and dark, at 2x, next to the old icon.
2. Check the new icon by eye against the reference SVG.
3. Run the parser unit test and the unsigned xcodebuild.
