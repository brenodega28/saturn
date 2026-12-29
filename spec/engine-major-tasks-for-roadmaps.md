---
title: "Engine: major tasks for roadmaps"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Builds the record, migration, routing and backfill", model: opus, model_reason: "Engine, migration and protocol work"}
  - {role: code-reviewer, name: Engine Reviewer, reason: Reviews routing and migration safety, model: opus, model_reason: Migration and routing need a careful read}
owner: ""
linked_runs: [120]
created: 2026-12-28
brief: "Add the major task record, its Pilot, report routing, live spec task status and the backfill."
---

Part of the roadmap “Group roadmap tasks under a major task”.

## Summary

Owns Packages/SaturnCore (Records, migrations, ChatSession+Tasks launchRoadmap, TaskReport, ChildTaskCards, SpecDraftInfo, list_tasks, close/delete dependents) and web/src/protocol.ts (types only). Implements every interface in the frozen contract and unit tests them, including a backfill test on a fixture with two roadmaps.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] All engine interfaces in the spec are implemented and unit tested
- [ ] Backfill groups existing roadmaps; non-roadmap tasks stay untouched
- [ ] protocol.ts mirrors the new fields; npm run build passes
- [ ] swift test for the touched suites passes

## Verification
