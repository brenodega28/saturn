---
title: "Instant mode, grill and model switching with a loading indicator"
status: in-progress
version: 1
workers:
  - {role: developer, name: "Mac & Core Dev", reason: "Optimistic picker state and spinner in the Mac composer, plus profiling and cutting the daemon and replica confirmation latency", model: opus, model_reason: Latency investigation across daemon command handling and replica sync}
  - {role: developer, name: Web Dev, reason: "Optimistic picker state, spinner and revert in Saturn Remote's composer", model: sonnet, model_reason: Small client UI change against an unchanged protocol}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the optimistic-state edge cases and the latency fix, model: opus, model_reason: Concurrency and state-sync review}
  - {role: qa-tester, name: QA, reason: "Runs touched suites, unsigned build, screenshots and a daemon-level timing check", model: sonnet, model_reason: Scripted checks}
owner: ""
linked_runs: [117]
created: 2026-12-12
brief: "The composer's Grill, Mode and Model pickers show your choice right away with a small spinner until the daemon confirms it. The round trip is profiled and made faster."
---

## Summary

Picking a Grill level, Spec/Vibe mode, or a model/effort in the composer takes seconds to show. The pickers render straight from the chat record in the replica. `ChatPlanPickers` reads `workspace.planOptions(for:)`, and `ChatModelPicker` reads `chatModel`/`chatEffort`. A change is sent with fire-and-forget `dispatch` (`chat.setPlanOptions` / `chat.setModel` in `Saturn/DaemonWorkspace+Composer.swift`), and the UI only updates after the daemon writes the row and the replica syncs back. Over SSH (the user's usual setup) and while the Commander is busy, that is slow. The daemon handlers themselves are only a SQL UPDATE (`AppDatabase.setPlanOptions`, `ChatSession.setChatModel`). The task has two parts. (1) Optimistic UI with a loading state, in the Mac app and Saturn Remote: keep a pending override per chat (mode, grill, model, effort) that the pickers show immediately, and show a small spinner in the picker's trigger while the command is in flight. Clear the override when the replica or record shows the new value, or when the command finishes. On failure, revert and show the existing alert or toast. Use `ActionKey`/pending-action tracking so a repeat selection while pending just replaces the target value. (2) Reduce the real latency: measure where the time goes (app send, SSH transport, daemon command queue/MainActor while agents stream, the replica change round trip, view refresh, including any coalescing added by task 178). Fix the biggest cost. Candidates: run these lightweight chat-setting commands without waiting behind busy work, push the changed task row to replicas promptly, and avoid a full `chatRevision` reload. Report the before/after timings. Ownership: the Mac/Core developer owns `Saturn/` and `Packages/SaturnCore`, and the Web developer owns `web/`. The daemon command names and JSON shapes stay unchanged (`chat.setPlanOptions {chatID, planMode?, grillLevel?}`, `chat.setModel {chatID, model?, effort?}`), so the two can't interfere.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] In the macOS composer, choosing a Grill level, Mode or Model/effort updates the picker label in the same frame, whether or not the Commander is working.
- [ ] While the change is in flight, the changed picker shows a small spinner in its trigger, and the spinner goes away once the daemon confirms.
- [ ] If the daemon command fails, the picker reverts to the stored value and the user sees the existing failure alert.
- [ ] Picking several values quickly ends on the last one chosen, with no flicker back to an older value when replica updates arrive.
- [ ] Saturn Remote's composer pickers behave the same way: an optimistic label, a pending spinner, and a revert on error.
- [ ] The builder measures and reports the time from selection to daemon confirmation before and after the change, locally and with the Commander busy, and removes the biggest measured cost on the confirmation path.
- [ ] Daemon protocol unchanged: `chat.setPlanOptions` and `chat.setModel` keep their names and params.
- [ ] Unit tests cover the pending-override logic (apply, confirm, rapid reselect, failure revert) in the app or Core and in web, and existing suites stay green.
- [ ] Light and dark screenshots of the pending state for the Mac composer via `scripts/render-view`, and phone-width screenshots for web.

## Verification
