---
title: Overseer heartbeat in the daemon
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Builds the scheduler, digest and setting", model: opus, model_reason: Engine and session-lifecycle work}
  - {role: code-reviewer, name: Engine Reviewer, reason: Reviews against the criteria, model: opus, model_reason: Concurrency and session timing need a careful read}
owner: ""
linked_runs: [133]
created: 2026-12-29
brief: "Add ProjectSettings.oversightMinutes and a scheduler that wakes each active task's Pilot with a status digest."
---

Part of the roadmap “Pilot overseer heartbeat”.

## Summary

Add `oversightMinutes` (default 15, 0 off) to ProjectSettings in Storage/RunRecords.swift, with a backward-compatible decode. Add an OversightScheduler in SaturnCore, modelled on IdleCleanupScheduler and wired into SaturnHost. For each task whose run has an active step, it builds a digest from live session, worker, question and hold state and wakes the Pilot with an `[Overseer check]` message once per interval. It skips the wake while the Pilot's turn is running and never stacks wakes. Update the Pilot prompt with how to handle the check. FakeClaude unit tests with an injected clock.

## Interfaces

- ProjectSettings.oversightMinutes: Int = 15 (0 = off), key `oversightMinutes`
- `[Overseer check]` digest message to the Pilot

## Out of scope

## Acceptance criteria

- [ ] The Pilot gets a digest at the interval while the run step is active, and not mid-turn, at 0, or after the task finishes.
- [ ] The digest reflects real agent silence, background jobs, open questions and the step age.
- [ ] Old ProjectSettings JSON decodes with oversightMinutes 15.
- [ ] The touched SaturnCore suites pass under timeout.

## Verification
