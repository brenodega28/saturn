---
title: "Plan limit alerts at 25%, 50% and 75%"
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the threshold engine, daemon live state, protocol mirror and the macOS and web alerts", model: opus, model_reason: "Spans the engine, the daemon protocol and two clients"}
  - {role: code-reviewer, name: Code reviewer, reason: "Reviews the branch against the spec, especially dedupe across reconnects", model: sonnet, model_reason: Well-scoped review}
  - {role: qa-tester, name: QA tester, reason: "Runs the targeted suites, the web tests and builds, and takes the screenshots", model: sonnet, model_reason: "Running suites and screenshots, well scoped"}
owner: ""
linked_runs: [97]
created: 2026-12-11
brief: "Each machine's daemon flags when a Claude or Antigravity session or weekly limit crosses 25%, 50% or 75%. The Mac app and Saturn Remote both notify you, labelled with the machine name."
---

## Summary

Every daemon already polls Claude and Antigravity usage (`PlanLimitsPoller`) and publishes `planLimits` in `LiveState`, but nothing tells you when a limit is filling up. This adds a SaturnCore `PlanLimitAlerts` that compares each poll with the last one and, for each provider (Claude, Antigravity) and window (session, weekly), records an alert when utilization first reaches 25%, 50% or 75%. Each threshold fires once per window period, keyed by provider + window + `resetsAt`, and the record of fired thresholds is persisted so a daemon restart doesn't repeat them. A jump straight past several thresholds sends one alert for the highest. Recent alerts (last 24 h) are published in `LiveState.planAlerts` with stable ids. The macOS app watches `planAlerts` on every connected daemon and posts a macOS notification for each id it hasn't seen (seen ids kept in client storage), titled with the provider, window and percentage, with the machine name as subtitle and the reset time in the body. Saturn Remote does the same: a browser notification when permission is granted, and otherwise an in-app toast. This task owns `Packages/SaturnCore/Sources/SaturnCore/Usage/`, the `planAlerts` field in `LiveState`/`SaturnHost`, a new `Saturn/AppModel+PlanAlerts.swift` and the web files for it, so it doesn't overlap the remote-notification fix, which owns `ChatNotificationFeed` and `DaemonWorkspace+Requests.swift`.

## Interfaces

- `PlanLimitAlerts` (SaturnCore/Usage): `func record(_ limits: PlanLimits, now: Date) -> [PlanLimitAlert]`, persisted fired keys in the daemon data dir
- `struct PlanLimitAlert: Codable { id: String; provider: "claude" | "antigravity"; window: "session" | "week"; threshold: 25 | 50 | 75; utilization: Double; resetsAt: Date?; at: Date }`
- `LiveState.planAlerts: [PlanLimitAlert]` (last 24 h), mirrored in `web/src/protocol.ts` as `planAlerts?: PlanLimitAlert[]` with the same JSON keys
- macOS: `AppModel+PlanAlerts.swift` posts `UNNotification`s (identifier `plan-<daemon>-<alert.id>`), with a 'Plan limits' toggle alongside the existing notification preferences
- Web: a `planAlerts` watcher that uses the `Notification` API when granted, else a toast; a one-time prompt to enable browser notifications; seen ids in localStorage

## Out of scope

- Web Push for when Saturn Remote is closed (needs a push service)
- User-configurable thresholds
- Alerts for spend in dollars (only subscription plan limits)
- Fixing missed chat notifications from remote machines (separate task)

## Acceptance criteria

- [ ] Unit tests: crossing 25, 50 and 75 fires once each per window period; a jump from 10% to 80% fires one alert for 75%; a new `resetsAt` re-arms all thresholds; a daemon restart with persisted state doesn't re-fire
- [ ] Alerts are produced for Claude session, Claude weekly, Antigravity session and Antigravity weekly independently
- [ ] Every connected daemon's alerts reach the macOS app as notifications labelled with that machine's name ('This Mac' for local), each exactly once across reconnects and app restarts
- [ ] Saturn Remote shows the same alerts at phone width: a browser notification when allowed, otherwise a toast; each alert shows once per browser
- [ ] The 'Plan limits' notification preference turns the macOS alerts off
- [ ] Web tests cover the watcher, dedupe and toast fallback; `npm run build` passes
- [ ] Screenshots: the macOS notification preference row in light and dark (scripts/render-view), and the web toast at phone width

## Verification

Run the Usage and Daemon SaturnCore suites under timeout with a fake limits fetcher that steps utilization through 10, 30, 55, 80, then a new resetsAt. Assert the LiveState alerts and that a restarted host doesn't repeat them. In web/, run npm test, npm run build and npm run screenshots with a demo daemon state that holds two machines' alerts. Build the unsigned app and render the preferences row with scripts/render-view.
