---
title: "Machine health problems in a tooltip, not inline on hover"
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer 1, reason: "Sonnet: a small UI deletion in one view plus its fixture", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Sonnet: checks the tooltip stays and the screenshots", model: sonnet}
owner: ""
linked_runs: [84]
created: 2026-12-11
---

## Summary

In the macOS sidebar's Machines list, hovering a row expands it inline with the problem lines (`MachineHealthRow`, `if isHovered || showsProblems`), which shifts the sidebar around. The row should stay the same height. The details already show in the native tooltip (`.help(hoverLines…)`), so the inline block goes. The row keeps its hover highlight. `showsProblems` and `MachinesSection.expandedIDs` were only there to force that block open, so both go too, and the render-view fixture is updated to match. Saturn Remote is unchanged: phones have no hover, so its tap-to-expand stays.

## Interfaces

- `Saturn/Views/V5/MachinesSection.swift`: delete the inline hover-lines VStack, `MachineHealthRow.showsProblems` and `MachinesSection.expandedIDs`; keep `.help(hoverLines.joined(separator: "\n"))` and the accessibility value
- `tools/render-view/Sources/Tool/Fixtures.swift`: MachinesSection fixture drops `expandedIDs`

## Out of scope

- Saturn Remote's Machines section
- Health thresholds or wording
- A custom tooltip view (the native .help tooltip is used)

## Acceptance criteria

- [ ] Hovering a machine row in the macOS sidebar no longer changes its height or shows inline problem lines; the native tooltip shows the same lines ('Healthy', or each problem)
- [ ] `showsProblems` and `expandedIDs` no longer exist; the VoiceOver label and value still include the problems
- [ ] Light and dark render-view screenshots of MachinesSection show compact rows; the unsigned xcodebuild passes

## Verification

Run `scripts/render-view --view MachinesSection` in light and dark and check the rows are compact. Then run the unsigned xcodebuild. Finally, read the diff to confirm `.help` is still attached to the row.
