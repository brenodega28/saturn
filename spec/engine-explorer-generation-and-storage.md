---
title: "Engine: Explorer generation and storage"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Builds storage, generation, diffing and commands", model: opus, model_reason: "Engine, migration and protocol work"}
  - {role: code-reviewer, name: Engine Reviewer, reason: "Reviews the diff logic, prompts and migration", model: opus, model_reason: Incremental diffing and migrations need care}
owner: ""
linked_runs: [123]
created: 2026-12-28
brief: "Store the Explorer map, run incremental AI generation, and serve it over the daemon."
---

Part of the roadmap “Project Explorer v6”.

## Summary

Owns Packages/SaturnCore: the migration, records, the generation runner (headless claude, read-only, project default chat model, at the base branch head), the map diff by id and file hashes, the work mapping from task diffs, the explorer.* commands and LiveState.explorers. Mirrors the new types in web/src/protocol.ts (types only, no UI) so the protocol stays in sync.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] All engine interfaces implemented as frozen
- [ ] Incremental regeneration proven by tests with a fixture repo and a fake claude: new items get pages, changed items are rewritten, removed items are deleted, the rest stay byte-identical
- [ ] A cancelled or failed run keeps the previous snapshot
- [ ] outOfDate and work mapping tested
- [ ] protocol.ts mirrored; npm run build passes

## Verification
