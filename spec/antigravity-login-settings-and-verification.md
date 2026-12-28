---
title: Antigravity login settings and verification
status: in-progress
version: 1
workers:
  - {role: developer, name: Saturn Dev, reason: "Implements Antigravity auth verification and login/logout commands in SaturnCore, mirrors DaemonEnvironment fields in web/src/protocol.ts, builds the Accounts/First-Run UI and render-view fixtures, and writes tests.", model: "agy:gemini-4-neon-medium", model_reason: Spans SaturnCore daemon/protocol/process-management and the SwiftUI app that compiles directly against SaturnCore types.}
  - {role: code-reviewer, name: Reviewer, reason: "Reviews the SaturnCore, macOS UI, and protocol changes against acceptance criteria and pins any real defects.", model: "agy:gemini-4-carbon-medium", model_reason: Well-scoped review of a single cohesive feature branch against the spec.}
  - {role: qa-tester, name: QA, reason: "Runs targeted test suites, builds the unsigned macOS app, verifies the login/verification flows, and checks light/dark screenshots.", skills: [qa-engineer], model: "agy:gemini-4-neon-medium", model_reason: "Runs end-to-end verification across daemon tests, unsigned app build, and rendered screenshots."}
owner: ""
linked_runs: [109]
created: 2026-12-28
brief: "Add Antigravity Google OAuth sign-in, sign-out, and account verification (`agy login --status` + `agy models`) to App Settings › Accounts, Project Settings › Accounts, and First-Run setup."
---

## Summary

Currently, Settings › Accounts only shows Claude access, and Antigravity authentication is inferred indirectly from `agy models` with manual Terminal instructions. This change adds structured Antigravity auth status and verification to SaturnCore by running `agy login --status` (to surface the signed-in email and auth method) alongside `agy models` (to confirm credentials work and count available models), adds daemon commands to run in-app Google OAuth sign-in (`agy login`) and sign-out (`agy logout`), and exposes a shared Antigravity account section with Sign In, Sign Out, and Verify controls across App Settings › Accounts, Project Settings (renamed from "Claude access" to "Accounts"), and First-Run setup.

## Interfaces

- `AntigravityStatus` (`Codable, Sendable, Hashable`): `.notInstalled`, `.broken(message: String)`, `.signedOut(problem: String?)`, `.signedIn(account: String?, authMethod: String?, verified: Bool, modelCount: Int, problem: String?)`, with `var isSignedIn: Bool` and `var isOK: Bool`
- `EnvironmentReport.agyStatus: AntigravityStatus?` (optional, default `nil`); `EnvironmentChecker.antigravityAuthStatus(from: String) -> AntigravityAuthStatus?` parsing `agy login --status` output
- `DaemonEnvironment.agyAccount: String?` and `DaemonEnvironment.agyReady: Bool?` (optional, mirrored in `web/src/protocol.ts` on `DaemonEnvironment`)
- `SettingsCommands.SignInAntigravity` (`"settings.signInAntigravity"`, `Response = DaemonEnvironment`) — runs `agy login` with 180s timeout, then `checkEnvironment()` and plan-limits refresh
- `SettingsCommands.SignOutAntigravity` (`"settings.signOutAntigravity"`, `Response = DaemonEnvironment`) — runs `agy logout` with 15s timeout, then `checkEnvironment()` and plan-limits refresh
- `SettingsSection.accounts` (title `"Accounts"`, symbol `"person.crop.circle"`, custom `Decodable` mapping legacy `"claudeAccess"` to `.accounts`)
- `AppModel.signInAntigravity()`, `AppModel.signOutAntigravity()`, `AppModel.verifyAntigravity()`, plus `@Observable` busy/error/lastVerified state for the Antigravity account view

## Out of scope

- Running a live test prompt (`agy -p`) during verification
- Remote SSH server Antigravity OAuth sign-in from the local Accounts settings pane (remote servers continue to show status in Servers settings)
- Adding an Accounts settings screen to the mobile web client (`web/` only mirrors the optional `DaemonEnvironment` fields in `src/protocol.ts`)
- Changing Claude sign-in to launch an in-app browser login flow

## Acceptance criteria

- [ ] `EnvironmentChecker.check()` runs `agy login --status` when `agy` is found, parses the signed-in email and auth method (e.g. `Signed in as user@example.com (Google OAuth).`), and when signed in runs `agy models` to verify credentials and populate `EnvironmentReport.agyStatus`, `agyModels`, and `agyProblem`.
- [ ] `AntigravityStatus` distinguishes `.notInstalled`, `.broken(message:)`, `.signedOut(problem:)`, and `.signedIn(account:authMethod:verified:modelCount:problem:)`; `isAntigravityReady` is `true` only when `agy` is found, signed in, and verified with at least one discovered model (while staying backward compatible when `agyStatus` is `nil`).
- [ ] `settings.signInAntigravity` executes `agy login` without blocking `@MainActor` (with a 180s timeout and concurrent-call guard), refreshes environment and plan limits on success, and returns the updated `DaemonEnvironment`; `settings.signOutAntigravity` executes `agy logout` (15s timeout), refreshes environment and plan limits, and returns the updated `DaemonEnvironment`.
- [ ] `RemoteAccessPolicy` continues to block `settings.signInAntigravity` and `settings.signOutAntigravity` for remote web clients, and `DaemonEnvironment` adds optional `agyAccount` and `agyReady` fields mirrored in `web/src/protocol.ts` without breaking decoding of older daemon payloads.
- [ ] App Settings › Accounts displays both Claude access and an Antigravity account section showing installation/auth/verification status (email, auth method, verified model count, or problem), with working Sign In (loading state while waiting for browser OAuth), Sign Out, and Verify buttons plus inline error feedback.
- [ ] Project Settings renames the "Claude access" section to "Accounts" (with icon `person.crop.circle`), decodes legacy `"claudeAccess"` persisted tab values as `.accounts`, and renders the shared Accounts view containing both Claude and Antigravity sections.
- [ ] First-Run setup upgrades its Antigravity row to reflect `isAntigravityReady` and lets users Sign In, Sign Out, and Verify Antigravity directly during initial setup.
- [ ] Unit and end-to-end tests cover `agy login --status` parsing, verification states, `SaturnHost` sign-in/sign-out/error/concurrency flows, `RemoteAccessPolicy`, `LiveState` compatibility, and `SettingsSection` decoding; `scripts/render-view` fixtures produce light and dark screenshots of the updated Accounts and Antigravity views.

## Verification

Run targeted SaturnCore suites (`swift test --package-path Packages/SaturnCore --filter 'EnvironmentCheckerTests|Antigravity|LiveStateCompatibilityTests|RemoteAccessBridgeTests|DaemonTests'`), web checks (`cd web && npm test && npm run build`), regenerate and build the unsigned macOS app (`xcodegen generate && xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO -derivedDataPath .build/DerivedData ...`), run `SaturnTests` if applicable, and render light and dark screenshots of the new Accounts / Antigravity views with `scripts/render-view`.
