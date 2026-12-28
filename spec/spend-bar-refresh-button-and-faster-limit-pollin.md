---
title: Spend bar refresh button and faster limit polling
status: in-progress
version: 1
workers:
  - {role: developer, name: Developer, reason: "Adds the button, wires the action and changes the poll intervals", model: sonnet, model_reason: Small change touching about 3 files}
  - {role: code-reviewer, name: Reviewer, reason: Checks the branch against the acceptance criteria, model: sonnet, model_reason: Small diff to review}
owner: ""
linked_runs: [111]
created: 2026-12-28
brief: "Adds a refresh button to the Commander sidebar's Spend card and makes plan limits refresh every minute (every 30 s when a limit is close to full)."
---

## Summary

The Spend card in the Commander sidebar (Saturn/Views/MainWindow/Sidebar/ChatSideBarCommanderSpend.swift, SpendSection, shown from ChatSideBarCommanderPane.swift) has no way to refresh it by hand, and plan limits go stale between polls. Add a small refresh button beside the "Spend" section title. It calls the existing AppModel.refreshPlanLimits() (sends UsageCommands.RefreshLimits to the daemon, which calls PlanLimitsPoller.refresh()). While the refresh runs, the button shows a spinner or rotating arrow and is disabled. Also change PlanLimitsPoller.interval from 5 minutes to 60 seconds and busyInterval from 60 to 30 seconds (Packages/SaturnCore/Sources/SaturnCore/Usage/PlanLimitsPoller.swift). Keep the existing failure backoff. Spend figures already update from the daemon's usage revision; the button only needs to trigger the limits refresh.

## Interfaces

- PlanLimitsPoller.interval = .seconds(60); PlanLimitsPoller.busyInterval = .seconds(30)
- SpendSection gains a refresh action (e.g. `onRefresh: () async -> Void`) wired to AppModel.refreshPlanLimits() from ChatSideBarCommanderPane

## Out of scope

- Web client changes
- Changing the RefreshLimits daemon command or its protocol
- Changing the backoff logic

## Acceptance criteria

- [ ] The Spend card header shows a refresh button with an accessibility label 'Refresh spend'
- [ ] Clicking it triggers RefreshLimits; the button is disabled and shows progress until the refresh finishes
- [ ] PlanLimitsPoller polls every 60 s normally and every 30 s when utilization is at or above the busy threshold; existing PlanLimitsTests are updated and pass
- [ ] render-view screenshots of the Spend section in light and dark are attached

## Verification

Run `timeout 900 swift test --package-path Packages/SaturnCore --filter PlanLimits`, run xcodegen and the unsigned agent build, and render SpendSection with scripts/render-view (add a fixture if none exists) in light and dark.
