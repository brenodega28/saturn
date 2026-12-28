---
title: Spend card shows only the plan limits that were used
status: in-progress
version: 1
workers:
  - {role: developer, name: Developer, reason: "Applies the same small filter in the macOS sidebar model and the web Commander pane, with tests and screenshots", model: sonnet, model_reason: Small UI tweak in two files with no protocol change}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks that both clients apply the same rule against the acceptance criteria, model: sonnet, model_reason: "Small, well-scoped diff"}
  - {role: qa-tester, name: QA Tester, reason: Runs the touched suites and checks the screenshots of both clients, model: sonnet, model_reason: Targeted suites and screenshots only}
owner: ""
linked_runs: [100]
created: 2026-12-28
brief: "The Commander sidebar's Spend card lists only the limit groups with usage above 0%. Unused groups (here the two Antigravity groups at 0%) disappear until they're used."
---

## Summary

The Spend card in the Commander sidebar (macOS `ChatSideBarCommanderModel`, web `CommanderPane`) lists every plan limit it knows: Claude 5-hour/weekly plus every Antigravity quota group, even ones at 0%. That's noise when only Claude was used. A limit group counts as used when its 5-hour or weekly window shows usage above 0%. Groups that aren't used are hidden, and they come back as soon as either window rises above 0%. The rule applies to each group separately: Claude, and each Antigravity group such as "Gemini Models" or "Claude and GPT models". So if only Gemini was used, only the Gemini rows show. Sign-in and keychain notes stay as they are. When every group is hidden, the card shows a short "No plan usage yet" note instead of bars.

## Interfaces

- macOS: the limit-bar builder in `Saturn/Views/MainWindow/Sidebar/ChatSideBarCommanderModel.swift` (around the `bars` loop) skips a group whose 5-hour and weekly usage are both 0
- Web: the matching bar builder in `web/src/components/CommanderPane.tsx` applies the same rule (Claude uses `utilization`, Antigravity uses `100 - remaining`)
- Empty-state note text: `No plan usage yet` when no group is used and there's no sign-in or keychain note
- No daemon protocol change

## Out of scope

- The full Spend & limits screen in the web client (`web/src/screens/SpendLimitsPanel.tsx`) and any macOS settings page: they keep listing every limit
- Today / This week dollar totals
- How the daemon fetches or reports limits

## Acceptance criteria

- [ ] With Claude above 0% and every Antigravity group at 0%, the macOS and web Spend cards show only the Claude 5-hour and Claude weekly rows
- [ ] When an Antigravity group's 5-hour or weekly usage rises above 0%, both of that group's rows appear, and other unused groups stay hidden
- [ ] A group with one window at 0% and the other above 0% shows both its rows
- [ ] When every group is at 0%, the card shows `No plan usage yet`, and an existing sign-in or keychain note still takes priority
- [ ] Unit tests cover the rule in both clients, and the SaturnUI/SaturnCore and web suites stay green

## Verification

Unit-test the bar builders on both sides with fixtures: Claude only, Claude plus one Antigravity group, a group with one window used, and nothing used. Run `npm test` and `npm run build` in `web/`, plus the unsigned agent build. Attach screenshots: `scripts/render-view` light and dark for the sidebar Spend card with the Claude-only fixture, and `npm run screenshots` at phone width for the Commander pane.
