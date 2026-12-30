---
title: Orbit runs named app instances
status: in-progress
version: 1
workers:
  - {role: developer, name: Orbit Dev, reason: "Builds the instance manager, daemon commands, tools and gate", model: opus, model_reason: Daemon protocol and process work}
  - {role: code-reviewer, name: Orbit Reviewer, reason: "Checks process cleanup and that the gate can't be skipped", model: opus, model_reason: Process and permission safety}
owner: ""
linked_runs: [151]
created: 2026-12-30
brief: "Moves app running into Orbit as named instances, with daemon commands and Commander tools that always ask you first."
---

Part of the roadmap “Named app instances run by Orbit”.

## Summary

Add an instance manager in SaturnCore hosted by saturnd: per-project named instances built on the existing AppRunner logic (process groups, port detection, log capture, grace period). Add the app.list, app.start, app.stop and app.logs commands and the app.instances event exactly as the interfaces freeze them, plus the Commander MCP tools list_apps, start_app, stop_app and app_logs. start_app and stop_app always raise a once-scoped run_apps permission card. Reuse task 262's once-only gate if it has merged, otherwise add the same never-remembered behaviour, and keep run_apps out of auto-allow in settings. Stop all instances cleanly when Orbit shuts down. Mirror the types in web/src/protocol.ts. Don't change Saturn/ views; the next task does that.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Unit tests: start two named instances, refuse a duplicate, stop one kills its process group, the logs are returned and the event fires on each change.
- [ ] Commander tool tests: a fresh card every call, Deny runs nothing, another project is refused, Pilots and crew don't get the tools.
- [ ] web npm test and npm run build pass with the mirrored types.
- [ ] The filtered SaturnCore suites pass under timeout.

## Verification
