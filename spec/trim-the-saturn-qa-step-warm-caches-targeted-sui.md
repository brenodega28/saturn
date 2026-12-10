---
title: "Trim the Saturn QA step: warm caches, targeted suites, screenshot tool, unsigned builds, headless instructions"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds and benchmarks the cache script, the render-view tool, the setup-script hook for QA worktrees and the doc and profile updates", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the cache approach for stale-build risks and the instructions for gaps, model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Runs the new QA flow on this change and reports the step time against the baseline, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [70]
created: 2026-12-10
---

## Summary

The last nine "Test end to end" steps on Saturn tasks took 12–42 min each, typically about 14. Commands account for 75–90% of that time, mostly rebuilding and re-running tests:
- **Cold builds:** each QA starts in a fresh worktree with an empty `.build` and a private DerivedData, so `xcodebuild` takes 1.5–7.6 min each time, 2–3 times per step.
- **Repeated full suite:** the full SaturnCore suite (2–5.5 min) runs 1–4 times, although the builder already ran it on the same code.
- **Throwaway screenshot packages:** ad-hoc Swift packages are built just to render macOS screenshots, 1.6–4.5 min each.
- **Waste:** a first `xcodebuild` that always fails on code signing, plus `find /`, `osascript` and polling on a host with no display.

This change makes five trims, aiming to bring a typical QA step down to about 5–7 min.

**1. Warm caches.** The developer adds `scripts/warm-worktree.sh`, which seeds a new worktree's build caches from the main checkout. The developer measures which approach actually avoids a cold build, among: APFS clones (`cp -c`) of `Packages/*/.build`, a shared SwiftPM dependency cache (`--cache-path`), and Xcode compilation caching or a cloned DerivedData. The fastest approach that gives a correct incremental build is kept, with before and after timings. Saturn runs the project setup script for QA integration worktrees too (today it may only run for builder worktrees, so the developer checks this and fixes it in AgentWorkflowDriver if needed).

**2. Targeted suites.** The QA tester runs the end-to-end scenario plus only the SaturnCore suites, SaturnUI tests and web tests for the areas the diff touches. It runs the full SaturnCore suite only when the QA worktree's tree differs from what the builder reported testing, for example when several builder branches were merged or main moved. Every test command runs with a timeout.

**3. Screenshot tool.** The developer adds a committed `scripts/render-view` command. It renders a named SwiftUI view from the app (or SaturnUI) with fixture data into light and dark PNGs at a given size. It builds once into a persistent cache, so later runs finish in seconds. Builders and QA use it instead of hand-made packages.

**4. Unsigned agent builds.** `xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO` becomes the documented agent build command in AGENTS.md and `.saturn/testing.yaml` notes. The user's own signed build is unchanged.

**5. Headless QA instructions.** `.saturn/agents/qa-tester.yaml`, the qa-engineer skill and `.saturn/testing.yaml` say what to do on a host with no display: don't launch the app or use `osascript`, use `scripts/render-view` and `npm run demo` plus `npm run screenshots`, never `find /` or a broad `pkill -f`, and run tests filtered and with timeouts.

**Workers.** One developer, since these files form one coherent tooling change, plus a reviewer and QA. It touches scripts/, AGENTS.md, .saturn/agents/qa-tester.yaml, .saturn/testing.yaml, .claude/skills/qa-engineer/SKILL.md and possibly AgentWorkflowDriver.swift. None of these overlap with the running tasks.

## Interfaces

- `scripts/warm-worktree.sh [<source-checkout>]`: seeds the current worktree's build caches; idempotent, safe when the source has no caches, and finishes in seconds
- Project setup script: Saturn runs it for QA integration worktrees as it does for builder worktrees (engine change in AgentWorkflowDriver / AgentRuntime+Workspaces only if it doesn't already)
- `scripts/render-view --view <TypeName> [--fixture <name>] [--size WxH] --out <dir>`: writes <name>-light.png and <name>-dark.png; built once into a persistent cache dir (e.g. ~/Library/Caches/saturn-render-view)
- Agent build command: `xcodegen generate && xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO`, documented in AGENTS.md and the testing.yaml notes
- QA instructions: a touched-area to suite map (SaturnCore source folder → `swift test --filter` suites, SaturnUI → its tests, web/ → npm test, screenshots), the rule for when the full suite is required, and `timeout` on every test command

## Out of scope

- Running QA on Sonnet instead of Opus
- Limiting how many heavy builds or tests run at once across tasks
- Fixing the hanging RemoteAccessServerTests and the timing-sensitive tests (worth a separate task)
- Fixing the SaturnTests link failure in swift-websocket/WSCore
- Changing the user's own signed build or release scripts

## Acceptance criteria

- [ ] The report includes measured cold vs warm timings for `swift build --build-tests` of SaturnCore and `xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO` in a fresh worktree, with and without `scripts/warm-worktree.sh`, and the chosen approach gives a correct build (no stale-output errors after a source change)
- [ ] A freshly prepared QA worktree on this project runs the setup script and starts with warm caches
- [ ] `scripts/render-view` renders at least one app view and one SaturnUI view to light and dark PNGs, and a second run finishes in under 30 s
- [ ] AGENTS.md, .saturn/testing.yaml and the QA profile and skill document the unsigned build command, the targeted-suite rule with timeouts, the full-suite condition, the screenshot tool and the headless don'ts
- [ ] On a real Saturn task run after this lands, the QA step finishes in 8 minutes or less with no cold build, with the time compared against the 14-minute baseline in the report
- [ ] `swift test --package-path Packages/SaturnCore` (with any engine change) and, in web/, `npm test` still pass

## Verification

In a fresh worktree, time a SaturnCore test build and an unsigned app build cold, then again after `scripts/warm-worktree.sh`. Change one source file and rebuild to confirm the build is correct. Run `scripts/render-view` twice on a SaturnUI view and an app view and check the PNGs and the second run's time. After merging, set or confirm `scripts/warm-worktree.sh` as the project's setup script, then run a tiny saturn-delivery task end to end. Read its QA transcript: check for no signing failure, no cold build, only targeted suites (unless the full-suite condition applies), and screenshots from render-view. Compare the QA step's duration with the 14-minute median baseline.
