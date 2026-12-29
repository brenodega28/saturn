---
title: "Web: v6 spec card, gate card and glow border"
status: in-progress
version: 1
workers:
  - {role: developer, name: Web Dev, reason: Builds the React cards and the CSS border, model: sonnet, model_reason: Client UI against a frozen contract}
  - {role: code-reviewer, name: Web Reviewer, reason: Checks the protocol mirror and the design match, model: sonnet, model_reason: Focused client diff}
  - {role: qa-tester, name: Web QA, reason: Runs the suites and phone-width screenshots, model: sonnet, model_reason: Runs commands and screenshots}
owner: ""
linked_runs: [117]
created: 2026-12-28
brief: "Rebuild the spec and gate cards in Saturn Remote with the same states, pickers, Stop and animated border."
---

Part of the roadmap “Spec and gate cards v6”.

## Summary

Owns web/** only: the protocol.ts and commands.ts mirrors of the frozen contract, the spec card and gate card components, a CSS conic-gradient glow border (@property angle, 6s, prefers-reduced-motion and a light-scheme palette), and the thread.ts parsing of leadRole/leadModel/stoppedAt/finding metrics. Works at phone width: crew rows stack, and the footer buttons wrap.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Vitest covers parsing the new fields, the picker sending chat.updateSpecWorker, Stop sending chat.stopTask, and the state switching.
- [ ] Phone-width screenshots of every spec and gate state match the design, with no horizontal scroll.
- [ ] npm test and npm run build pass.

## Verification

In web/: npm test, npm run build, npm run screenshots.
