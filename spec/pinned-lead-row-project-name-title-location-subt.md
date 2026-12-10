---
title: "Pinned Lead row: project name title, location subtitle"
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer, reason: "Makes the one-file SwiftUI change, builds the app and takes light and dark screenshots", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the branch against the acceptance criteria and the screenshots, model: sonnet}
owner: ""
linked_runs: [62]
created: 2026-12-10
---

## Summary

Redesign the pinned Lead row in the macOS sidebar (Saturn/Views/V5/PinnedLeadRow.swift). Today its title is the fixed text "Lead", with a subtitle (project tile, project name and an SSH machine label) that shows only when more than one project is open. After this change the title is the project name. The subtitle always shows and contains only the location: "Local" for a project on this Mac, or "SSH · <host>" for a remote daemon, where the host comes from the workspace's display name (SSHDestination.displayName). The sparkles glyph, the unread and needs-you dot, the "Needs you" tag, the history button, the context menu, the selection and hover styling, and click-to-open all stay as they are. The `showsProject` parameter goes away because the row always shows the project now. This is a small, view-only change in one file (plus its call site in the same file), so one developer builds it and a reviewer checks it.

## Interfaces

- PinnedLeadRow(project:) — the `showsProject` parameter is removed; the PinnedLeadRows call site is updated to match
- Title: Text(project.name), with the same weight rules as today's "Lead" title (semibold, or bold when there is a badge), on one line with tail truncation
- Subtitle: "Local" when !workspace.isRemote, "SSH · \(workspace.displayName)" when workspace.isRemote; 11.5pt, Tokens.text2, one line
- Accessibility label: "Lead chat, <project name>, <Local | SSH · host>" plus the existing needs-you/unread suffix

## Out of scope

- The chat header and window title of an open Lead chat
- The History popover and context menu entries for archived chats
- Saturn Remote (web/)
- MachineLabel and other sidebar rows (task rows, project filter bar)
- Any daemon or protocol change

## Acceptance criteria

- [ ] The pinned Lead row's title is the project name, not "Lead"
- [ ] For a local project the subtitle reads "Local"
- [ ] For a project on an SSH daemon the subtitle reads "SSH · <host>", using the same host string the sidebar shows elsewhere for that machine
- [ ] The subtitle shows even when only one project is open
- [ ] The subtitle no longer shows the project tile or a second copy of the project name
- [ ] The sparkles glyph, badge dot, "Needs you" tag, history button, context menu, selection and hover look the same as before
- [ ] Long project names and host names truncate on one line without pushing out the history button
- [ ] `xcodegen generate` and `xcodebuild -scheme Saturn build` succeed with no new warnings

## Verification

Run `xcodegen generate` and `xcodebuild -scheme Saturn build`, then launch Saturn. Open one local project and check the pinned row: the title is the project name and the subtitle reads "Local". Open a second project, local or over SSH if one is configured, and check that each row shows its own project name and the right subtitle ("SSH · host" for the remote one). Trigger a needs-you or unread task update and check that the badge and the "Needs you" tag still render next to the new title. Open the history button and the context menu to confirm both still work. Take light and dark screenshots of the sidebar showing the row in each state.
