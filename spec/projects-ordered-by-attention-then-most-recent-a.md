---
title: "Projects ordered by attention, then most recent activity"
status: in-progress
version: 1
workers:
  - {role: developer, name: "Mac & Core Dev", reason: "Shared ordering function in ProjectSidebar/ProjectRecency and the multi-daemon sort in ChatSidebar/SidebarGroups, plus tests", model: sonnet, model_reason: "Small, well-scoped sort change in about 5 files"}
  - {role: developer, name: Web Dev, reason: "Mirror the ordering in web/src/chats.ts and fleet.ts, plus tests and screenshots", model: sonnet, model_reason: Small client mirror}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks both clients sort identically and attention is defined consistently, model: sonnet, model_reason: Small diff review}
owner: ""
linked_runs: [119]
created: 2026-12-12
brief: "The sidebar's Projects list puts projects that need you on top, and orders everything else by most recent activity, across every machine. This applies on macOS and Saturn Remote."
---

## Summary

Today the Projects section ranks projects into three buckets: needs-you = 0, running or queued = 1, idle = 2 (`ProjectSidebar.build` rank in `Packages/SaturnCore/Sources/SaturnCore/Pipeline/ProjectSidebar.swift`, plus `ProjectMerge.rank` / `sortedByRank` in `Saturn/Views/MainWindow/Sidebar/SidebarGroups.swift`). On macOS, `ChatSidebar` (line ~83) merges each daemon's entries with a stable rank-only sort, so within a bucket local projects come before SSH projects in workspace order, not by activity. The new order has two tiers. Tier 0: projects needing attention, meaning a needs-you or stuck task or Commander (the existing needsYouCount), or a task ready to merge that waits for approval. Tier 1: every other project. Within each tier, sort by most recent activity, newest first. Activity is the latest of the project's chats' last activity, createdAt and updatedAt, and project.lastOpenedAt (`ProjectRecency.lastUsed`), compared across all machines; break ties by name. Running or queued status no longer changes the order. Put the comparison in SaturnCore as one function both macOS views use: ProjectSidebar takes lastActivity per project, and ChatSidebar sorts the merged multi-daemon list by (tier, lastActivity desc, name). Mirror it in `web/src/chats.ts` (`projectEntry` rank and `compareProjectEntries`) and in `web/src/fleet.ts`, which merges machines. Keep the "Active first" label. `opensByDefault` should stay sensible: attention projects open by default, others keep their current behaviour.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] A project with a needs-you or stuck task or Commander, or a task ready to merge, is always listed above every project without one, on macOS and web.
- [ ] Within the attention tier and the rest, projects are ordered by most recent activity, newest first, regardless of which machine they're on (local and SSH projects interleave by activity).
- [ ] A project with running tasks but no attention is ordered by its activity only; there is no extra running bucket.
- [ ] The ordering is a single SaturnCore function with unit tests: attention beats recency, recency across daemons, name tie-break, and running doesn't promote. Web has matching Vitest tests for `compareProjectEntries`/fleet merge.
- [ ] The "Needs you" filter and project badges behave as before.
- [ ] SaturnCore (filtered), SaturnUI and `npm test` stay green, and there are render-view light/dark screenshots of the sidebar plus phone-width web screenshots showing the new order.

## Verification
