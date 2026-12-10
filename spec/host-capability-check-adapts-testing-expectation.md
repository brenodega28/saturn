---
title: Host capability check adapts testing expectations
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the probe, expectation resolution, run/prompt/gate integration, daemon command and app UI as one task: they share types and can't be tested apart", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews the branch against the spec and pins risky lines (shell probe, migration, gate logic)", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Runs the suites, uses the app end to end with a capability-limited host, and takes screenshots", skills: [qa-engineer], model: opus}
owner: ""
linked_runs: [60]
created: 2026-12-09
---

## Summary

Saturn asks agents for screenshots, app runs and integration tests even when the machine running them can't do any of that. A headless SSH server has no display, a Mac may lack Screen Recording permission, and a box may have no docker or network access. This change adds a capability probe that runs on the project's machine (local or SSH). It checks for a display, a headless browser, xcodebuild, docker, network egress and non-interactive sudo, and maps each one to the testing expectations it makes possible. Before each run starts, Saturn works out the effective expectations. Any expectation the host can't meet is swapped for a fallback (for example, screenshots become headless-browser screenshots, then a recording or test log as evidence), and is dropped with a stated reason only when no fallback exists. The effective expectations replace the raw `testing.yaml` block in builder and QA prompts and drive the "UI change without a screenshot" gate. The probe runs on connect (or project open for local projects), at the start of every run, and from a manual Re-check button. Results show in the project view, and a notice on the run and spec page says what was downgraded and why. The probe is one task because the engine logic, prompts, gate and app UI all depend on the same types and can only be tested together.

## Interfaces

- SaturnCore `HostCapability` enum: `display`, `headlessBrowser`, `xcodebuild`, `docker`, `networkEgress`, `sudo` (raw values snake_case)
- SaturnCore `HostCapabilities` (Codable): `host: String?` (nil = local), `available: Set<HostCapability>`, `details: [HostCapability: String]` (e.g. path found or why missing), `checkedAt: Date`
- SaturnCore `HostCapabilityProbe`: one shell round trip through the same transport git uses (local Process or `SSHClient`). Display: macOS = trial `screencapture -x` to a temp file in a GUI session (catches missing Screen Recording permission); Linux = `$DISPLAY`/`$WAYLAND_DISPLAY` set, or `xvfb-run`/`Xvfb` installed. Headless browser: `chromium`/`google-chrome`/`chrome` on PATH or a Playwright browser cache. xcodebuild: `xcodebuild -version` succeeds. Docker: `docker info` succeeds within a timeout. Network egress: a short HTTPS HEAD to a fixed public endpoint (e.g. `https://github.com`) with a 5 s timeout, no project data sent. Sudo: `sudo -n true`. Each check is time-boxed so a hung check can't stall a run
- SaturnCore `EffectiveExpectations.resolve(testing: TestingExpectations, capabilities: HostCapabilities) -> EffectiveExpectations` (pure): for each expectation, `kept`, `fallback(String)` or `dropped(reason: String)`. Mapping: screenshots → needs display; fallback headless-browser screenshots; then a recording/terminal log as evidence. use_app → needs display (GUI apps) or for web/servers runs headless; fallback: drive it through a headless browser or curl the dev server; drop if neither. integration → needs docker or network egress for real dependencies; fallback: run against whatever services exist on the host and say so; drop otherwise. e2e → browser-based flows need a headless browser or display; fallback: CLI/API-level e2e. unit → always kept. `promptBlock` / `qaGuide` equivalents render the effective list plus one line per downgrade telling agents what to do instead
- Storage: latest `HostCapabilities` per (host) persisted in the app database (migration), and the run records the `EffectiveExpectations` it started with so the notice survives restarts
- LeadChat run start: probe (reuse a result younger than ~1 minute) before builders spawn, resolve, store on the run. A probe failure doesn't block the run: it falls back to the last stored result, else to raw `testing.yaml`, and notes that
- AgentWorkflowDriver: builder and checker prompts use the run's effective expectations; the screenshot gate (`expectsScreenshots`) accepts the fallback evidence kinds when screenshots were downgraded, and is skipped when they were dropped
- Daemon command `recheckHostCapabilities { projectId }` -> `{ capabilities: HostCapabilities }`, and `hostCapabilities` on the project state. Mirrored as types in `web/src/protocol.ts` (no web UI)
- App: project view (ProjectOverview, and RemoteProjectView for SSH) shows a capabilities section listing each capability with found/missing, its detail, the 'checked N ago' time and a Re-check button. Run page and spec page show a notice when expectations were downgraded: '<expectation> → <fallback>' or '<expectation> dropped: <reason>'

## Out of scope

- Installing missing tools on the host (Xvfb, Chrome, docker) or asking for permissions automatically
- Capability UI in Saturn Remote (web): only protocol types are mirrored
- Periodic background re-checks (TTL) or re-checks on app activation
- New expectation kinds in testing.yaml
- Letting the user override the computed result per run

## Acceptance criteria

- [ ] On a host with no display and no headless browser, a run with `screenshots` expected tells builders and QA that screenshots are replaced by a recording/terminal-log evidence fallback, and the 'UI change without a screenshot' gate doesn't fire when that evidence is attached
- [ ] On a host with a headless browser but no display, screenshots fall back to headless-browser screenshots and the prompts say so
- [ ] When no fallback exists, the expectation is dropped with its reason in the prompts, and QA's guide no longer fails the check for it
- [ ] On a host that has every capability, prompts are identical to today's `testing.yaml` output
- [ ] The probe runs when an SSH project connects and when a local project opens, at the start of every run, and when Re-check is clicked; the project view shows each capability, its detail and the check time
- [ ] A Mac without Screen Recording permission reports `display` as missing, with a detail naming the permission
- [ ] A run whose expectations were downgraded shows a notice on its run page and spec page listing each downgrade; a run with none shows no notice
- [ ] A failing or timed-out probe never blocks a run; the run uses the last stored result (or raw testing.yaml) and says so
- [ ] The effective expectations a run started with persist across an app/daemon restart
- [ ] Unit tests cover `EffectiveExpectations.resolve` for every expectation × capability combination that matters, and the probe's output parsing; probe tests run the real script through a fake `ssh` like the existing RemoteHost tests
- [ ] `swift test --package-path Packages/SaturnCore` and `npm test` / `npm run build` in web/ pass; the app builds with xcodebuild

## Verification

Run `swift test --package-path Packages/SaturnCore` and, in web/, `npm test` and `npm run build`. Build the app (`xcodegen generate`, `xcodebuild -scheme Saturn build`) and launch it. On a local project, open the project view, check the capabilities list, click Re-check and confirm the time updates. Simulate a missing display by using a fake host or a PATH/env override in the fake-ssh test harness, so the probe reports no display and no browser. Start a small run, then confirm the builder prompt and QA guide show the fallback, the gate accepts a log/recording as evidence, and the run and spec pages show the downgrade notice. Restart the app and confirm the notice is still there. Take screenshots of the project view capabilities section and the run-page notice in light and dark.
