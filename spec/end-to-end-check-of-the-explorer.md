---
title: End-to-end check of the Explorer
status: in-progress
version: 1
workers:
  - {role: developer, name: Integration Dev, reason: Fixes integration gaps found end to end, model: sonnet, model_reason: Small fixes across a merged tree}
  - {role: qa-tester, name: Explorer QA, reason: Runs real generation and checks the whole flow, skills: [qa-engineer], model: opus, model_reason: Judging AI output quality and incremental behavior needs care}
owner: ""
linked_runs: [128]
created: 2026-12-28
brief: "Run real Generate and incremental regenerate on sample repos with the merged app and daemon, and fix what breaks."
---

Part of the roadmap “Project Explorer v6”.

## Summary

After both tasks merge: build the unsigned app, run a real Generate through the daemon on a small Django-style and a small Next.js-style sample repo, change, add and remove files, regenerate, and check the incremental result, the out-of-date state, the dots and the screens. Fixes small integration gaps it finds.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] A real Generate produces a sensible map and pages for both sample repos
- [ ] Regenerating after edits touches only the affected items
- [ ] Screenshots of the real result in light and dark

## Verification
