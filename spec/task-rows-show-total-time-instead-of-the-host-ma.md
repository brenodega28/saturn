---
title: Task rows show total time instead of the host machine
status: in-progress
version: 1
workers:
  - {role: developer, name: App Dev, reason: "Adds TaskDuration with tests, updates TaskChatRowLabel and TaskChatRow, and fixes the render-view fixtures; about 4 files", model: sonnet, model_reason: "Small, well-scoped UI change with a pure helper"}
  - {role: qa-tester, name: QA, reason: Runs the suite and the build and checks the renders, skills: [qa-engineer], model: sonnet, model_reason: Simple checks}
owner: ""
linked_runs: [111]
created: 2026-12-12
brief: "The sidebar's task rows drop the machine icon and host name, since the project already shows the machine. They show how long the task has taken instead: wall clock from creation until it finished or closed, ticking live while it's open."
---

## Summary

In the left sidebar, `TaskChatRowLabel` (Saturn/Views/MainWindow/Sidebar/ProjectSectionView.swift) renders a second line: the merge-queue state, the cost, then a laptop or server icon with the host ("This Mac" or the SSH host). The host is redundant because the project section already shows it.

This change replaces the icon and host with the task's total wall-clock time. It runs from `chat.createdAt` to the earlier of `finishedAt` and `closedAt`, or to now while the task is still open. Open tasks tick live, refreshing once a minute. Duration logic lives in SaturnCore as a pure, tested function, and the view only renders it. The `host` and `isRemote` parameters are removed from TaskChatRowLabel and its call sites (TaskChatRow and the render-view fixtures). The other rows (Commander row, draft rows, project header) keep their machine labels.

## Interfaces

- New SaturnCore type `TaskDuration` (`Packages/SaturnCore/Sources/SaturnCore/Rendering/TaskDuration.swift`), with `static func end(of chat: Chat) -> Date?`. It returns `min(finishedAt, closedAt)` over the non-nil values, or nil while the task is open.
- `TaskDuration.interval(of chat: Chat, now: Date) -> TimeInterval` returns `(end(of:) ?? now) - createdAt`, clamped at 0 or more.
- `TaskDuration.label(_ interval: TimeInterval) -> String`: under 1 minute is "<1m", then "12m", "1h 12m" (whole hours show as "3h"), and from one day on "2d 3h" ("2d" when the hours are 0).
- Changed: `TaskChatRowLabel.init(summary:crew:title:)` and `init(summary:crew:)`. The `host` and `isRemote` parameters are removed. The second line is now [queue state ·] [cost ·] duration, then the crew avatar. Open tasks wrap the duration in `TimelineView(.periodic(from: .now, by: 60))`.
- Changed: the TaskChatRow accessibility label replaces ", on <host>" with ", took <duration>" (or ", running for <duration>" while open).

## Out of scope

- The Commander row, draft rows, project header and chat side bar, which keep their machine labels
- The web client's task rows
- Work-time measurement (sum of runs)
- The right-hand last-activity timestamp, which stays

## Acceptance criteria

- [ ] Task rows in the sidebar no longer show a laptop or server icon or a host name
- [ ] A finished or closed task shows the time from createdAt to the earlier of finishedAt and closedAt, and doesn't change afterwards
- [ ] An open task shows the time from createdAt to now and updates at least once a minute without other activity
- [ ] A reopened task (finishedAt and closedAt cleared) ticks live again
- [ ] TaskDuration unit tests cover end(of:) for open, finished-only, closed-only and both (earlier wins), plus the label boundaries: 59s → "<1m", 60s → "1m", 3600s → "1h", 4320s → "1h 12m", 86400s → "1d", 97200s → "1d 3h"
- [ ] The cost and merge-queue state still render before the duration with the same separators, and the crew avatar stays on the trailing edge
- [ ] Light and dark render-view screenshots of the sidebar show the duration in place of the host
- [ ] The SaturnCore TaskDuration suite passes and the unsigned agent build succeeds

## Verification

Run `swift test --package-path Packages/SaturnCore --filter TaskDuration` under `timeout`. Run `xcodegen generate`, then the unsigned agent build. Take `scripts/render-view` screenshots of the sidebar (ProjectSectionView and the fixture with task rows) in light and dark, with fixtures covering one open task and one finished task.
