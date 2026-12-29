---
title: "Engine: spec worker edits, task stop, gate finding metrics"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Adds the two daemon commands, the migration and the gate metrics", model: opus, model_reason: Daemon protocol and migration work}
  - {role: code-reviewer, name: Engine Reviewer, reason: Checks the contract and the resume semantics, model: opus, model_reason: Run-state and protocol subtleties}
owner: ""
linked_runs: [115]
created: 2026-12-28
brief: "Add chat.updateSpecWorker and chat.stopTask, and give gate findings value, limit and files."
---

Part of the roadmap “Spec and gate cards v6”.

## Summary

In Packages/SaturnCore: SpecWorker gets leadRole/leadModel, plus the chat.updateSpecWorker command and handler. Approval must use the edited workers. chat.stopTask pauses the run and stops the task's agents, sets Chat.stoppedAt (with a GRDB migration) and resumes on the next user message. GateFinding gets value/limit/files, filled by the size, duplication and complexity scanners. Owns Packages/SaturnCore/** only; no app or web files.

## Interfaces

- chat.updateSpecWorker, chat.stopTask, SpecWorker.leadRole/leadModel, Chat.stoppedAt, GateFinding.value/limit/files exactly as in the top-level interfaces.

## Out of scope

## Acceptance criteria

- [ ] Unit tests cover updateSpecWorker: model change, role change, wrong kind refused, closed spec refused, and the approved task using the edited worker.
- [ ] Tests cover stopTask pausing the run and agents and a user message resuming it, with stoppedAt broadcast in live state.
- [ ] Tests cover value/limit/files on size, duplication and complexity findings, with the JSON shape as frozen.
- [ ] The report states the exact command names and JSON shapes.

## Verification

timeout 1500 swift test --package-path Packages/SaturnCore filtered to Spec, Gate and Chat suites, then the full suite once.
