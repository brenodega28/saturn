---
title: "Empty project hint: Chat with Commander"
status: in-progress
version: 1
workers:
  - {role: developer, name: Sidebar Dev, reason: Changes the empty-project hint on the Mac sidebar and in Saturn Remote, model: sonnet, model_reason: Small UI change across about 4 files}
  - {role: code-reviewer, name: Reviewer, reason: Checks that both clients open the Commander chat and no new chat path is left, model: sonnet, model_reason: Small diff}
  - {role: qa-tester, name: QA, reason: "Runs the web tests and the Mac build, and takes light, dark and phone screenshots", model: sonnet, model_reason: Well-scoped UI check}
owner: ""
linked_runs: [135]
created: 2026-12-12
brief: "An expanded project with nothing active now reads \"No active task · Chat with Commander\", and the link opens that project's current Commander chat instead of starting a new chat. Same on the Mac sidebar and Saturn Remote."
---

## Summary

The empty state under an expanded project in the sidebar says "No active chats · New chat" and the link starts a new task chat. Change the text to "No active task · Chat with Commander". The link opens the project's current Commander chat, the same thing clicking the project row does. On the Mac that is `workspace.openMainChat(in:)`, the action ProjectSectionView already gets as `openCommander`. On the web it is ChatsDrawer's `openCommander(entry)`: it opens `entry.commander` when there is one and calls `openCommanderChat` otherwise. Both clients change so they stay in sync. One builder handles both, since the change is about 4 files.

## Interfaces

- macOS: `EmptyProjectHint` in Saturn/Views/MainWindow/Sidebar/ProjectSectionView.swift takes `openCommander: () -> Void` in place of `newChat`. Text "No active task · ", then the link button "Chat with Commander" with the accessibility label "Chat with this project's Commander"
- If nothing else uses ProjectSectionView's `newChat` parameter once the hint stops using it, remove it, and remove what callers pass for it
- web: ProjectRow's empty `li.no-active` reads "No active task · Chat with Commander". Its button calls `onOpenCommander`. Drop `onNewChat` from ProjectRowProps if nothing else uses it, and remove it from ChatsDrawer's call
- No daemon protocol change

## Out of scope

- Other New chat entry points: the header button, ⌘N, context menus, the project page and the palette
- Changing how the Commander chat is created or picked
- spec/ docs other than this spec

## Acceptance criteria

- [ ] On the Mac, an expanded project with no active, queued or ready chats shows 'No active task · Chat with Commander'
- [ ] On the Mac, clicking 'Chat with Commander' opens that project's current Commander chat, the same page the project row opens. It does not create a new chat or draft
- [ ] In Saturn Remote, the empty project list shows 'No active task · Chat with Commander', and clicking it opens the project's Commander chat. If there is none yet, it calls openCommanderChat
- [ ] In Saturn Remote, the link stays disabled while the project's machine is offline
- [ ] web tests (chatsDrawer.test.tsx, fleet.test.tsx) are updated and cover the click opening the Commander chat. `npm test` and `npm run build` pass
- [ ] The unsigned Mac app build succeeds. The SaturnCore MachineTests still pass, or are updated if the shared chatsText string changes

## Verification

Run `npm test` and `npm run build` in web/, then `npm run screenshots` at phone width with an empty project expanded. Run xcodegen and the unsigned xcodebuild, then render the sidebar with an empty expanded project through scripts/render-view in light and dark (add a fixture if needed). Check that the Mac click goes to openMainChat.
