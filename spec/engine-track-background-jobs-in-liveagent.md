---
title: "Engine: track background jobs in LiveAgent"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: Parses the stream events and publishes live state, model: opus, model_reason: Daemon protocol and session-state change}
  - {role: code-reviewer, name: Engine Reviewer, reason: Checks the event mapping and the lifecycle edge cases, model: sonnet, model_reason: "Small, focused engine diff"}
owner: ""
linked_runs: [118]
created: 2026-12-28
brief: Parse background job start and end events from Claude Code and publish them in LiveAgent.backgroundJobs.
---

Part of the roadmap “Background jobs indicator”.

## Summary

Owns Packages/SaturnCore/** and the type mirror in web/src/protocol.ts. Adds the ClaudeEvent cases, the run_in_background fallback, per-session tracking in AgentSession, clearing on process exit, and publishing through LiveState. Check the event shapes against the installed claude version and record the exact JSON in the report.

## Interfaces

- LiveAgent.backgroundJobs and LiveBackgroundJob exactly as in the top-level interfaces.

## Out of scope

## Acceptance criteria

- [ ] Unit tests cover every event path in the frozen contract, plus dedupe and clearing on exit.
- [ ] LiveAgent decodes old JSON without backgroundJobs.
- [ ] web/src/protocol.ts mirrors the type, and npm run build passes in web/.

## Verification

timeout 1200 swift test --package-path Packages/SaturnCore filtered to ClaudeEvent, AgentSession and LiveState suites; npm run build in web/.
