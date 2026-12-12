---
title: The General skips repo setup and onboarding
status: in-progress
version: 1
workers:
  - {role: developer, name: Developer, reason: "Guard the global project in app setup/onboarding and in Core onboarding paths, plus tests", model: sonnet, model_reason: "Small, well-scoped guards across about 6 files"}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks every onboarding entry point is guarded and repo onboarding is unchanged, model: sonnet, model_reason: Small diff review}
owner: ""
linked_runs: [116]
created: 2026-12-12
brief: "Opening the General no longer starts the \"Set up / check repo\" onboarding, because the global project isn't a repository."
---

## Summary

When the General's global "All projects" project (kind `.global`, `Project.isGlobal`) is selected, the app runs the onboarding flow meant for repositories. `OnboardingDefinition.needsOnboarding(repository:)` returns true because there is no `.saturn` config, and `DaemonWorkspace.needsSetup` is also true for the same reason. `MainWindowView`'s `.task(id: model.currentRef)` calls `openOnboardingIfNeeded`, which sends `chat.openOnboarding`, so the General is told to onboard (check the repo, propose a setup). The fix skips global projects everywhere in the setup and onboarding flow. In the app: `needsSetup`, `isPendingSetup`, `applyRecommendedSetup`, `openOnboardingIfNeeded` and `openOnboarding` in `Saturn/DaemonWorkspace+Setup.swift`. In Core, `ChatSession.openOnboarding` and `rerunOnboarding`/`checkCanRerunOnboarding` refuse a global project with a clear error, and the `chat.openOnboarding` and `chat.rerunOnboarding` handlers return that error. If the global project already has an open onboarding chat ("Set up All projects", `isOnboarding == true`), clear its `isOnboarding` flag on daemon start or in `globalProject()`, so it acts as a normal General chat with no onboarding prompt or proposeSetup tool. The AgentRuntime onboarding instructions and AgentRunDriver's `.proposeSetup` are also skipped for global-project chats. The web client already has no openOnboarding call, so it needs no change; if it shows a rerun-onboarding action for the General, hide it. Files: `Saturn/DaemonWorkspace+Setup.swift`, `Packages/SaturnCore/Sources/SaturnCore/Pipeline/ChatSession.swift`, the related daemon handlers, `AgentRuntime.swift`/`AgentRunDriver.swift`, `AppDatabase` (stale-flag cleanup) and tests.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Selecting the General (global project) in the macOS app never sends `chat.openOnboarding`, never runs ProjectSetup, and never shows the pending-setup screen.
- [ ] `ChatSession.openOnboarding` and `rerunOnboarding` throw for a project whose kind is `.global`, and no onboarding chat or prompt is created.
- [ ] A global-project chat never gets the onboarding instructions or the proposeSetup tool, even if its `isOnboarding` flag is set.
- [ ] An existing global-project chat with `isOnboarding == true` is cleared to a normal chat on daemon start, so the General chat isn't titled or treated as "Set up All projects" afterwards.
- [ ] Normal repository projects still onboard exactly as before; existing onboarding tests stay green.
- [ ] Unit tests cover global refusal in ChatSession, the stale-flag cleanup, and the app's `needsSetup`/onboarding guards (or the Core logic they call).

## Verification
