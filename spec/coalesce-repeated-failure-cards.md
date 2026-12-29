---
title: Coalesce repeated failure cards
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: Implements failure-card coalescing in SaturnCore, model: opus, model_reason: Engine and DB work}
  - {role: code-reviewer, name: Reviewer, reason: Reviews the branch against the criteria, model: sonnet, model_reason: "Small, well-scoped diff"}
owner: ""
linked_runs: [132]
created: 2026-12-29
brief: "A repeated failure for the same agent, such as \"Builder 34 is stuck\", updates one card with a count instead of stacking a new card every 15 minutes."
---

## Summary

StallReporter (Packages/SaturnCore/Sources/SaturnCore/Pipeline/StallReporter.swift) creates a new `failure` ChatRequest every time an agent goes silent again. Task 234 got 12 separate "Builder 34 is stuck" cards between 15:48 and 19:06, each with its own Dismiss. Coalesce these in the engine so every client (macOS and web) shows one card. When a failure card would be raised for the same agent (or the same run when there is no agent) with the same kind and title as an existing card from the same run, update that card instead of inserting a new one. Refresh its body and createdAt to the latest occurrence, add the repeat count to the body (e.g. "No output for 17 min. It may be waiting on a prompt or a hung command. · Happened 5 times"), and reopen it if it was dismissed. Put the logic in one shared place (e.g. an AppDatabase method `raiseOrUpdateFailure` or a coalescing path in createChatRequest for kind .failure) so other repeatable failure cards can use it, and switch StallReporter and any other repeatable failure sources in ChatStage to it. Make sure the daemon broadcasts the updated card so the open clients refresh it in place. Also add a one-off cleanup in the same path or a migration that leaves at most one open failure card per agent, title and run, dismissing older duplicates. No protocol shape changes: the count lives in the body text.

## Interfaces

## Out of scope

- New UI for a repeat badge in macOS or web
- Coalescing question, permission or approval cards
- Changing stall detection thresholds

## Acceptance criteria

- [ ] Reporting the same agent stalled N times in one run leaves exactly one failure ChatRequest row for that agent and title, with the latest body, a 'Happened N times' suffix for N>1, and the latest createdAt.
- [ ] If that card was dismissed, the next occurrence reopens the same row (status open), not a new row.
- [ ] Different agents, different titles or different runs still get separate cards.
- [ ] The updated card reaches connected clients through the existing snapshot or live update path (covered by a test), so the macOS and web UI show one card updating in place.
- [ ] StallReporterTests updated and new unit tests cover coalescing, reopening and separation; the touched SaturnCore suites pass.
- [ ] No change to daemon command names or JSON shapes; web/src/protocol.ts is untouched.

## Verification

Run the StallReporter and chat request suites with `timeout` via `swift test --package-path Packages/SaturnCore --filter`, and add a test that drives several stalls through the daemon broadcast path and asserts a single updated card.
