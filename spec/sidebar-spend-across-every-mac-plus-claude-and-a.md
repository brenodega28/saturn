---
title: "Sidebar spend across every Mac, plus Claude and Antigravity plan limits"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "One builder: the daemon poller, LiveState shape, app popover and web panel share one protocol change; mostly UI and a small parser, so Sonnet suffices", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the branch against the spec, model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Checks the real agy/Claude limits on this Mac and takes the screenshots, model: sonnet}
owner: ""
linked_runs: [77]
created: 2026-12-10
---

## Summary

The "$X · wk" widget at the bottom of the sidebar is stuck at $0. It reads `local.weeklySpend`, which counts usage from this Mac's own engine only, and all agent work runs on the connected remote Mac (whose engine logged $257 today).

**Spend.**
- The widget shows the week's total across every connected daemon, local and remote.
- Its popover lists this week and this month for each Mac ("This Mac", "SSH · host" or the remote's name), then the totals.
- A daemon that's offline shows its last known value with an "offline" tag.

**Limits.** Clicking the widget also shows the plan limits for this Mac's own logins.
- **Claude:** the 5-hour and weekly percentage used, with reset times, from the existing PlanUsage fetch through the Claude Code keychain token.
- **Antigravity:** each quota group from `agy usage` (e.g. Gemini Models, Claude and GPT models), with the 5-hour and weekly remaining percentage and reset time.
- A provider that isn't installed or signed in shows "Not signed in", not an error.

**Saturn Remote** gets the same panel from the drawer, showing the spend and limits of the daemon serving it (a phone only reaches that one engine). For that reason each daemon fetches its own host's limits, Claude and Antigravity alike, and publishes them in LiveState. The macOS app shows the limits from its local daemon.

## Interfaces

- AntigravityUsage.parse(_ output: String) -> [AntigravityQuota] in SaturnCore/Usage: parses the tab-separated `agy usage` lines (group, window name, remaining %, optional ISO reset) into {group, window: .fiveHour|.weekly, remaining: Double, resetsAt: Date?}
- A daemon-side PlanLimitsPoller that polls Claude PlanUsage and `agy usage` (with a timeout, 5-minute interval, refreshed on request and with backoff on error) and publishes LiveState.planLimits: {claude: {session: {utilization, resetsAt}?, week: {…}?, needsSignIn: Bool}?, antigravity: {quotas: [{group, window, remaining, resetsAt}], needsSignIn: Bool}?, updatedAt}. This is mirrored in web/src/protocol.ts, with the exact JSON shape in the report
- A daemon command `usage.refreshLimits` that forces a poll and returns planLimits
- A LiveState spend summary `spend: {weekUSD, monthUSD}` per daemon, so the app can sum it across connections without reading each replica DB, and the web can show it
- AppModel.weeklySpend and monthlySpend sum over all connected daemon workspaces. The SpendPopover gets per-Mac rows plus Claude and Antigravity limit sections
- Saturn Remote: a Spend & limits panel opened from ChatsDrawer, showing the same sections for the serving daemon

## Out of scope

- Showing limits for accounts logged in on other Macs
- Budgets or alerts when a limit is close (the existing provider-failover behaviour is unchanged)
- Changing the full Usage page beyond keeping its totals consistent
- Cost per task or per chat breakdowns

## Acceptance criteria

- [ ] With the app connected to a local daemon with $0 and a remote daemon with weekly usage, the sidebar widget shows the remote's weekly total (sum of both), not $0
- [ ] The popover lists each connected Mac's week and month spend and the totals; an offline daemon shows its last value tagged 'offline'
- [ ] The popover shows Claude 5-hour and weekly usage % with reset times for this Mac's login, or 'Not signed in' when there's no token
- [ ] The popover shows each Antigravity quota group from `agy usage` with 5-hour and weekly remaining % and reset times, or 'Not signed in'/'Not installed' when agy is missing or logged out
- [ ] AntigravityUsage.parse handles the real `agy usage` output (including a missing reset time), and the poller times out a hung `agy` without blocking the daemon
- [ ] Saturn Remote's drawer opens a Spend & limits panel with the same sections for its daemon, at phone width
- [ ] Unit tests cover the parser, the spend summation across workspaces, and the planLimits encoding; touched SaturnCore suites, SaturnUI tests and web npm test pass with timeouts
- [ ] Light and dark screenshots of the popover (scripts/render-view, with fixtures for two Macs and both providers) and a phone-width web screenshot are attached

## Verification

On this Mac:
1. Run the dev daemon and check LiveState.planLimits against `agy usage` and the Claude plan endpoint.
2. Check that the daemon's spend summary matches `select sum(costUSD) from usage where recordedAt >= <week start>`.
3. Render the SpendPopover with two-Mac fixtures through scripts/render-view, in light and dark.
4. In web `npm run demo`, open the drawer panel at phone width.
5. Run the parser and summation unit tests, the touched SaturnCore suites under timeout, and web `npm test` and `npm run build`.
