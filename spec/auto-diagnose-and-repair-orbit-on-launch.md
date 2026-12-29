---
title: Auto-diagnose and repair Orbit on launch
status: in-progress
version: 1
workers:
  - {role: developer, name: Doctor Dev, reason: Builds OrbitDoctor and wires it into launch, model: opus, model_reason: "Process, socket and launch-lifecycle work"}
  - {role: code-reviewer, name: Doctor Reviewer, reason: Checks the kill and repair safety, model: opus, model_reason: Process termination needs a careful read}
  - {role: qa-tester, name: QA, reason: Runs suites and screenshots the new screens, skills: [qa-engineer], model: sonnet, model_reason: Well-scoped check}
owner: ""
linked_runs: [140]
created: 2026-12-29
brief: "When the app opens on this Mac, it checks Orbit for common problems, fixes them, and tells you what it fixed."
---

Part of the roadmap “Orbit: rename, self-repair and Explorer logo”.

## Summary

Add `OrbitDoctor` in SaturnCore with injected probes and actions. Checks: staleSocket (socket file but nothing listening, so remove and start); hung (a live pid that doesn't answer hello within the timeout, so terminate that pid and restart); outdatedBuild (the running build differs from the app, so restart when idle, otherwise keep today's alert); launchAgent (missing or disabled, so re-register; requiresApproval gives needsUser with System Settings guidance); lockedDatabase (another saturnd pid holding saturn.sqlite, so stop that pid, never touch the file); crashLoop (repeated exits in a short window, so stop retrying, needsUser, log tail). Wire it into Launch.start in Saturn/SaturnApp.swift and Saturn/LocalDaemon.swift for the local daemon only. The splash shows 'Checking Orbit…'. After connecting, a dismissable note lists the fixes. On failure, the error screen lists each check with its status and a Copy details button.

## Interfaces

- OrbitDoctor.diagnose(probes:) -> OrbitReport; OrbitDoctor.repair(_:actions:) -> OrbitReport
- OrbitCheck{kind, status: ok|fixed|needsUser|failed, detail}

## Out of scope

## Acceptance criteria

- [ ] Unit tests for every check's detect and fix path with fake probes, including the crash loop stopping retries and needsUser for LaunchAgent approval.
- [ ] Only saturnd processes identified by pid are terminated. saturn.sqlite is never deleted or written by the doctor.
- [ ] Remote daemons are never diagnosed.
- [ ] The repair note and the failure screen with check results render in light and dark (render-view).
- [ ] SaturnCore (filtered, under timeout) passes and the unsigned build succeeds.

## Verification
