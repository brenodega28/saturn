---
title: "Left bar v6: projects hold their chats (macOS and mobile)"
status: in-progress
version: 2
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "Opus: macOS sidebar rebuild plus the shared SaturnCore helper the web client mirrors", model: opus}
  - {role: developer, name: Developer 2, reason: "Sonnet: Saturn Remote drawer in web/ only (owns web/src, web/test, web/scripts), building on the helper contract stated in the spec", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Sonnet: reviews both clients against the spec and checks sort parity", model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: "Sonnet: renders both states on macOS and at phone width and compares them with the artboards", model: sonnet}
owner: ""
linked_runs: [88]
created: 2026-12-11
---

## Summary

This rebuilds the macOS sidebar, and Saturn Remote's chats drawer on mobile, to match the "Left bar v6" page of the design canvas (artboards "Projects hold their chats" and "Needs you filter on", component `V7Side`, option B). The one change from the design: where it shows a coloured letter tile per project ("S", "P", "M", "L"), Saturn uses the sparkles star glyph the current Commander rows use.

**Layout, top to bottom:**
1. **Header:** "Add project" and "New chat" icon buttons.
2. **Search and filter:** the Search ⌘K field, with a **Needs you** toggle next to it showing the count of things waiting for you, pink when on.
3. **Section head:** "Projects" with the project count and the hint "Active first". With the filter on it reads "Needs you", with the hint "Tap again to show all".
4. **Project rows**, one per open project, sorted needs-you first, then running, then idle. Each row shows:
   - the star glyph and the project name;
   - a subtitle with a laptop or server icon: "Commander · Local" or "Commander · SSH · <host>";
   - count pills: pink for chats needing you, purple for running ones;
   - a chevron.
   Clicking the row opens that project's Commander chat. The chevron expands or collapses the row.
5. **Task chat rows** inside an expanded project. Each row shows:
   - its status glyph (needs you, stuck, building, in review, not started, finished);
   - its title and its time;
   - its cost · host;
   - a crew icon when agents are working;
   - the existing subtask dropdown ("1 subtask · 0 done").
   An expanded project with nothing active shows "No active chats · New chat".
6. **Finished row:** "Finished N · Closed M ›" opens the history.
7. **Machines strip:** one compact row per machine, with its health dot, laptop or server icon, short name, and three mini CPU/RAM/Disk meter bars. The tooltip gives the full name and state.
8. **Footer:** Usage, Settings and the "$N · wk" spend button with its popover.

**Needs you filter on:** only projects with chats needing you show. They're expanded and list only their needs-you and stuck chats.

**Mobile (Saturn Remote).** The chats drawer gets the same structure and behaviour at phone width:
- a Search field plus the Needs you toggle;
- the Projects head, with star project rows that expand into their task chats;
- the Finished row;
- the Machines strip, showing the serving daemon only, since a phone reaches one engine;
- the Spend & limits entry.

Mobile differences: touch targets are at least 44 px, tapping a row opens the Commander chat, the chevron is its own 44 px button, and hover tooltips become tap-to-expand.

**Shared logic.** The sort, filter and count rules live in SaturnCore and are mirrored exactly in web/src/chats.ts, so both clients agree.

**Kept:** the General row stays above the Projects section, also with the star. The Merge Queue group from task 152 becomes a section above Projects if 152 has landed. The colour tokens are unchanged.

## Interfaces

- macOS: `Saturn/Views/V5/ChatSidebar.swift` (and new focused views, e.g. `ProjectSection`, `ProjectRow`, `NeedsYouToggle`, `MachinesStrip`) replace today's grouped chat list and the separate Commander rows. The old Commander rows, `SidebarGroups` grouping and the full Machines section go
- Web: `web/src/screens/ChatsDrawer.tsx` (plus components such as `ProjectRow`, `NeedsYouToggle`, `MachinesStrip`) replaces the grouped list and the GeneralRow/Commander rows with the same structure; styles live in styles.css using the existing tokens
- Filter and expanded state: macOS uses AppStorage per daemon (`sidebar.needsYouOnly`, `sidebar.projectOpen.<daemon>-<projectId>`); web uses localStorage, wrapped in try/catch, with the same keys
- Sorting and counts: a SaturnCore helper (e.g. `ProjectSidebar.sections(chats:stages:)`) built on ChatStage/ChatGroup, where needs-you includes stuck and running is building or in review. It has unit tests, and a TypeScript mirror in web/src/chats.ts has Vitest tests with the same cases
- `MachinesStrip` reuses HostHealth (level, cpu/memory/disk percent, problems as tooltip on macOS and tap-to-expand on web)
- Render-view fixtures and web demo data: a local and an SSH project, a stuck chat, a running chat with a subtask, an idle project and two machines, in the default and Needs-you-on states

## Out of scope

- The design's options A and C, and its tab bar
- Other Mobile v6 screens (chat, task, project pages)
- Changing chat or task behaviour, the Usage page or Settings
- Coloured per-project letter tiles (replaced by the star)

## Acceptance criteria

- [ ] The macOS sidebar matches the Left bar v6 artboard (option B) in order, spacing and type: header buttons, Search plus Needs you toggle, Projects head, project rows with subtitle, pills and chevron, nested task chat rows with status glyph, time, cost · host and subtasks, the Finished row, the machines strip and the footer
- [ ] Saturn Remote's chats drawer shows the same sections and rows at phone width (390 px), with touch targets of at least 44 px, no horizontal scroll, and the Needs you toggle, expand/collapse and tap-to-open working
- [ ] Every project row and the General row use the sparkles star glyph used by today's Commander rows, on macOS and web; no coloured letter tiles appear anywhere
- [ ] Projects sort needs-you first, then running, then idle, identically on macOS and web (shared test cases); the expanded state and the filter persist across relaunch or reload
- [ ] The Needs you toggle shows the count, filters to projects with needs-you or stuck chats, expands them and lists only those chats; toggling again restores the full list
- [ ] An expanded project with no active chats shows 'No active chats · New chat', which starts a new task chat in that project, on both clients
- [ ] The machines strip shows each connected daemon on macOS (the serving daemon on web) with health dot, short name and CPU/RAM/Disk mini bars, with problems in a tooltip (macOS) or on tap (web)
- [ ] Light and dark render-view screenshots of both states and phone-width web screenshots of both states are attached next to the design artboards; the unsigned xcodebuild, touched SaturnCore and SaturnUI tests under timeout, web npm test and npm run build pass

## Verification

1. Render the macOS sidebar fixtures with `scripts/render-view` in light and dark, in the default and Needs-you-on states.
2. Run `npm run demo` plus `npm run screenshots` for the web drawer at 390 px in both states.
3. Compare both sets side by side with the canvas artboards V7LeftBar and V7LeftBar_Need. The design is at https://claude.ai/artifact/2rBPXF4C8fJi8RvWDGB9BD, page "Left bar v6"; its component source is project/V7Side.dc.html, option "b".
4. Run the shared sort and filter test cases in Swift and Vitest.
5. Run the unsigned xcodebuild, the web tests and the web build.
