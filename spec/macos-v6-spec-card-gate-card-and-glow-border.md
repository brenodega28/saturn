---
title: "macOS: v6 spec card, gate card and glow border"
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: Builds both cards and the border in SwiftUI, model: sonnet, model_reason: "UI work against a frozen contract, under 10 files"}
  - {role: code-reviewer, name: Mac Reviewer, reason: Compares the cards with the design and the contract, model: sonnet, model_reason: Reads a focused UI diff}
  - {role: qa-tester, name: Mac QA, reason: Builds and screenshots every state in light and dark, model: sonnet, model_reason: Runs builds and render-view}
owner: ""
linked_runs: [116]
created: 2026-12-28
brief: Rebuild SpecCard and the gates hold card from the design and add the animated GlowBorder to SaturnUI.
---

Part of the roadmap “Spec and gate cards v6”.

## Summary

Owns Packages/SaturnUI (GlowBorder), Saturn/Views/Chat/SpecCards.swift, Saturn/Views/Chat/HoldCards.swift (gates case into a new GateCard view file), the DaemonWorkspace methods updateSpecWorker/stopTask that send the frozen commands, and render-view fixtures. Builds against the frozen contract and decodes the new optional fields. Tests use stubbed data until the engine merges.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] render-view fixtures for SpecCard (waiting with agent picker open, model picker open, started, stopped) and GateCard (folded, open, allowed, stopped), in light and dark, match the design.
- [ ] GlowBorder turns once every 6s, appears only on waiting cards, uses the softer light palette, and is still under Reduce Motion (SaturnUI test plus a fixture).
- [ ] The pickers and Stop call the frozen commands. Unit tests cover the changed-dot logic and the estimate.

## Verification

xcodegen generate, the unsigned agent build, swift test for SaturnUI, scripts/render-view for each fixture.
