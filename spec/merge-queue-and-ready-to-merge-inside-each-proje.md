---
title: Merge queue and Ready to merge inside each project
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer Mac Sidebar, reason: "Moves the groups into ProjectSectionView, adds the collapsed badge, fixtures and tests", model: sonnet, model_reason: SwiftUI sidebar change in a few files}
  - {role: developer, name: Developer Web Sidebar, reason: "Moves the groups into ProjectRow in the web drawer, adds the badge, CSS and tests", model: sonnet, model_reason: "Small React change, no protocol change"}
  - {role: code-reviewer, name: Reviewer, reason: Checks both branches follow the same grouping and badge rules, model: sonnet, model_reason: Small UI diff}
  - {role: qa-tester, name: QA, reason: "Targeted suites, unsigned build, screenshots on both clients", model: sonnet, model_reason: Targeted checks only}
owner: ""
linked_runs: [102]
created: 2026-12-11
brief: "The top-level \"Merge Queue\" and \"Ready to merge\" groups move into each project's section in the left bar, on the Mac and in the web client. A collapsed project shows a small merge badge with the number of queued tasks."
---

## Summary

Today both sidebars list "Merge Queue" and "Ready to merge" as global groups above Projects: `ChatSidebar` uses `StatusGroup(.mergeQueue/.readyToMerge)` on macOS, and `ChatsDrawer` has sections in the web client. With several projects you can't tell which project a queued task belongs to. Each project's expanded section will now start with two small sub-groups, shown only when non-empty: "Merge queue" lists the project's queued tasks in queue order with their state (Queued, Merging, Conflict, Resolving, Held, Failed), and "Ready to merge" lists the project's tasks waiting for final approval. Below them come the project's other tasks and drafts as today. A task appears in only one place. When a project is collapsed, its row shows a merge badge (a merge glyph plus the count of queued tasks) next to the existing commander badge. A project with a queued task ranks as active (like running) in the "Active first" order. Ready-to-merge tasks keep the rank and needs-you behaviour they have today. Nothing changes in SaturnCore or the protocol, because the data already exists (`queueEntry` on each summary, `live.mergeQueue` on the web). Two builders, split by area: macOS (`Saturn/Views/V5/ChatSidebar.swift`, `ProjectSectionView.swift`, `SidebarGroups.swift`, the render-view fixtures, the app tests) and web (`web/src/screens/ChatsDrawer.tsx`, `web/src/components/ProjectRow.tsx`, `web/src/chats.ts`, `web/src/styles.css`, `web/test/`). They share no files.

## Interfaces

- No daemon, SaturnCore or protocol change. Inputs: ChatSummary.queueEntry (macOS) / queueEntryOf(chat, live) (web); ChatGroup.groupedTasks / groupTasks for mergeQueue and readyToMerge membership
- Per-project sub-group order inside an expanded project: "Merge queue" (queue order, with state label) → "Ready to merge" → the project's other task rows → drafts; each sub-group is hidden when empty and has a small header with a count
- Collapsed project row: a merge badge (SF Symbol `arrow.triangle.merge` on macOS, the matching inline icon on the web) plus the queued count, shown when count > 0; accessibility label "<n> tasks in the merge queue"
- Ranking: a project with ≥1 queued task ranks at least as running; the global Merge Queue and Ready to merge groups are removed from both sidebars
- macOS: ProjectSectionView gains `queued: [ChatSummary]` and `ready: [ChatSummary]` (or one equivalent per-project grouping), built in ChatSidebar.sidebarSections
- Web: ProjectRow props gain `queued` and `ready` summaries (or an equivalent per-project grouping in chats.ts)

## Out of scope

- Daemon, merge queue behaviour or protocol changes
- Reordering or removing queue entries from the sidebar
- Changes to the General row or the Finished history
- A merge queue page or view outside the sidebar

## Acceptance criteria

- [ ] Neither the Mac sidebar nor the web drawer shows a top-level "Merge Queue" or "Ready to merge" group
- [ ] An expanded project with queued tasks shows a "Merge queue" sub-group at the top, in queue order, with each task's queue state
- [ ] An expanded project with tasks awaiting final approval shows a "Ready to merge" sub-group below the merge queue and above the other tasks
- [ ] Each task appears exactly once in the sidebar
- [ ] A collapsed project with queued tasks shows a merge badge with the count; with none, no badge
- [ ] A project with a queued task sorts as active in "Active first"
- [ ] Tasks from different projects or machines land in their own project's section
- [ ] Unit tests cover per-project grouping, ordering and the badge count on both clients; `npm test` and the app tests touched stay green
- [ ] Screenshots: macOS light and dark (expanded with both sub-groups, and collapsed with the badge) via scripts/render-view; the web at phone width via npm run screenshots

## Verification

macOS: add render-view fixtures with two projects, one holding a merging task, a queued task and a ready-to-merge task, and render the sidebar expanded and collapsed in light and dark. Run `xcodegen generate` and the unsigned agent build, and run the app tests for the grouping. Web: run `npm test` and `npm run build`, add the same fixture to the screenshots and run `npm run screenshots` at phone width. End to end: against a test daemon with a task in the merge queue, confirm both clients show it under its project and not at the top level.
