---
title: Debug command that records a full demo run
status: in-progress
version: 1
workers:
  - {role: developer, name: Demo Dev, reason: "Builds DemoScenario in SaturnCore plus the app's recorder, driver and Debug menu items; they share one tightly coupled flow, so one builder", model: opus, model_reason: ScreenCaptureKit/AVFoundation plus an async state machine against live daemon state}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the debug-only gating, that the recording file is always closed, and the scenario's edge cases", model: sonnet, model_reason: Mostly a scoped review of a single feature}
  - {role: qa-tester, name: QA, reason: Runs the SaturnCore suite and both Debug and Release builds, model: sonnet, model_reason: Runs the standard suites and builds}
owner: ""
linked_runs: [107]
created: 2026-12-28
brief: "Debug ▸ Record Demo creates a fresh empty repo, adds it as a project, types a todo-app request to the Commander, approves the spec, lets the crew build, review and merge it, and records the Saturn window to an .mp4 the whole time. Debug builds only."
---

## Summary

For the LinkedIn video, a debug-only command runs Saturn's golden path by itself and films it. It starts a ScreenCaptureKit recording of the main window (Retina, 60 fps, H.264 .mp4 in ~/Movies). It creates ~/Saturn Demo/todo-app-<timestamp> as an empty git repo with an initial commit, adds it as a project and opens its Commander chat. It types a fixed prompt into the composer at human speed (asking for a tiny single-page todo web app, telling the Commander to draft a spec without questions) and sends it. It waits for the spec card and opens it on screen for a few seconds before approving. It follows the task chat while the crew builds and checks, answers any card that blocks progress with its default or approve option, approves the final step and stops once the task has merged. The scenario's step logic lives in SaturnCore as a UI-free state machine that reacts to daemon state, so it can be unit tested. The app owns recording, typing animation and navigation. A floating stop button and a timeout (default 45 min) end the recording safely, and the file is always closed so that it plays.

## Interfaces

- SaturnCore: `DemoScenario` state machine with steps `.createRepo, .addProject, .typePrompt, .awaitSpec, .showSpec, .approveSpec, .followTask, .answerCards, .approveFinal, .awaitMerge, .done, .failed(String)`. `func next(for state: DemoObservation) -> DemoAction`, where DemoObservation is built from existing daemon state (chat messages, spec drafts, task status, pending cards, merge queue) and DemoAction is navigate/type/send/approve/answer/wait/finish.
- SaturnCore: `DemoScript` constants: the prompt text, typing speed, spec dwell time and default timeout.
- App (#if DEBUG only): Debug menu item 'Record Demo…' (⌥⌘R) and 'Stop Demo Recording'. `DemoRecorder` wraps SCStream + AVAssetWriter and writes ~/Movies/Saturn Demo <yyyy-MM-dd HH.mm>.mp4. `DemoDriver` runs DemoScenario against the current workspace using only existing daemon commands.
- No new daemon commands or protocol changes.

## Out of scope

- Release builds (the menu items and code are compiled out)
- Video editing, speed-ups, captions or voiceover (done afterwards by the user)
- Recording audio or the mouse cursor
- Running the demo on SSH hosts or in the web client
- Making the agents' output deterministic

## Acceptance criteria

- [ ] In a Debug build, Debug ▸ Record Demo… asks for Screen Recording permission if needed, then runs the whole flow unattended from a new empty repo to a merged task.
- [ ] The prompt is typed visibly into the Commander composer, character by character, before it is sent.
- [ ] The spec review stays on screen for at least 4 seconds before it is approved.
- [ ] Any card blocking the task (question, permission, gate decision, final approval) is answered automatically with its approve or default option.
- [ ] Recording stops and a playable .mp4 is written when the task merges, when Stop is pressed, on timeout or on failure; a failure shows an alert naming the failed step.
- [ ] None of the demo code or menu items appear in a Release build (verified by building Release and searching the binary or the menu definition).
- [ ] DemoScenario has unit tests covering the happy path, a Commander that asks a question, a gate finding, and the timeout.
- [ ] SaturnCore suite and the unsigned Debug build are green.

## Verification

Unit tests for DemoScenario in SaturnCore with fake observations. Unsigned Debug and Release builds, with a check that the demo symbols and menu items are absent from Release. Agent hosts have no display, so the recording itself can't be tested by the crew: the user runs Debug ▸ Record Demo… once on their Mac (ideally right after Clear All Data) and confirms the .mp4 plays and shows the full flow.
