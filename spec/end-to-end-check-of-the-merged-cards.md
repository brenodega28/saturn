---
title: End-to-end check of the merged cards
status: in-progress
version: 1
workers:
  - {role: developer, name: Integration Dev, reason: Fixes seams between the clients and the engine, model: sonnet, model_reason: "Small fixes, if any"}
  - {role: qa-tester, name: E2E QA, reason: Runs the full user flow across all three areas, model: opus, model_reason: Cross-area flow with run-state edge cases}
owner: ""
linked_runs: [121]
created: 2026-12-28
brief: "Once all three parts merge, run the whole flow through the daemon and both clients, and fix any seams."
---

Part of the roadmap “Spec and gate cards v6”.

## Summary

Exercises the merged engine, app and web together: draft, change a worker, approve, hit a size gate, stop, resume, allow. Fixes small integration mismatches between the clients and the engine.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The full flow passes through the daemon (npm run demo, render-view with live fixtures), and both clients show the right state at each step.
- [ ] Any mismatch found is fixed, with tests.

## Verification

SaturnCore suite, web npm test, the unsigned build, the flow run and screenshots.
