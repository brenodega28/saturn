---
title: "Project row: task count on the sparkles icon, open-project button at the end"
status: in-progress
version: 1
workers:
  - {role: developer, name: UI Dev, reason: Small UI change in the Mac sidebar row and the web project row., model: sonnet, model_reason: A UI tweak in a few files.}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the badge logic and accessibility against the spec., model: sonnet, model_reason: Small UI diff.}
  - {role: qa-tester, name: QA Tester, reason: Builds and checks the screenshots on Mac and web., skills: [qa-engineer], model: sonnet, model_reason: Screenshots and suites only.}
owner: ""
linked_runs: [133]
created: 2026-12-12
brief: The sidebar project rows show their task count as a badge on the sparkles (Commander) icon instead of as pills at the end. A new open-project button sits at the far right of each Mac row.
---

## Summary

The Mac sidebar's `ProjectRow` (`Saturn/Views/MainWindow/Sidebar/ProjectSectionView.swift`) shows `CommanderGlyph` (sparkles) with only a small colour dot. The needs-you and running counts are `CountPill`s at the trailing end of the row, before the chevron. This task changes the row in four ways:
1. Move the task indicator onto the glyph. `CommanderGlyph` gets a numeric corner badge. When `needsYouCount` > 0, the badge shows that number in `Tokens.need` (light blue, per task 184). Otherwise, when `runningCount` > 0, it shows the running count in `Tokens.build`. Otherwise it keeps the current dot for ready-to-merge or unread. The two `CountPill`s are removed from the row's end.
2. Add an open-project icon button at the far right end of the row, after the chevron. It is a small plain icon (SF Symbol `arrow.up.forward.square` or similar) with the help text and accessibility label "Open <name> project page", and it calls `workspace.openProject(project)`. It is hidden for the global/General project (`CommanderRow.opensProjectPage`).
3. The merge-queue badge stays where it is when the row is collapsed.
4. The General's `CommanderRow` gets the same numeric glyph badge where it applies, and the accessibility labels keep the counts.

Saturn Remote's `web/src/components/ProjectRow.tsx` mirrors part 1: the needs-you or running count moves from the trailing pills into a badge on the `global-glyph` sparkles icon. Web has no project page, so it gets no open-project button.

One builder owns these files: `ProjectSectionView.swift`, `CommanderRow.swift`, the render-view fixtures, `web/src/components/ProjectRow.tsx` and its CSS and tests. The Mac and web parts don't share files.

## Interfaces

## Out of scope

- A project page in Saturn Remote.
- Changing the project ordering or the task rows under a project.

## Acceptance criteria

- [ ] A Mac project row with tasks needing the user shows the count as a light-blue badge on the top-right of the sparkles icon, with no trailing count pill.
- [ ] With nothing needing the user but tasks running, the badge shows the running count in the build colour. With neither, the old dot behaviour for ready-to-merge or unread is unchanged.
- [ ] Each non-global Mac project row has an open-project icon button at the far right, after the chevron, that opens the project page. The General row has none.
- [ ] Clicking the row body still opens the Commander chat, and the chevron still collapses and expands.
- [ ] Accessibility labels still announce the need-you and running counts, and the new button has an 'Open <name> project page' label.
- [ ] Saturn Remote's project row shows the same count badge on its sparkles glyph instead of trailing pills.
- [ ] Light and dark `scripts/render-view` screenshots of the sidebar rows (needs-you, running, idle) and phone-width web screenshots. `npm test` and `npm run build` pass, and the unsigned Mac build compiles.

## Verification

Render the sidebar with `scripts/render-view` in light and dark for rows with needs-you, running and idle states. Run `npm run screenshots` for web. Build the app unsigned, and run `npm test`.
