---
title: "Global Lead: a project-free Lead chat that can create tasks in any project on this Mac"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the global project, role, tools and routing in SaturnCore, then the macOS and web UI on top, since every part depends on the new chat kind", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the migration, the permission model of the non-read-only Lead, the cross-project task routing and the web protocol mirror", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Uses the global Lead end to end in the app and Saturn Remote, including a cross-project task", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [71]
created: 2026-12-10
---

## Summary

This spec adds a global Lead: a Lead chat that isn't tied to a project. It works like a full Claude Code session, and it can also create tasks in any open project. This spec covers the global chat itself and creating tasks in projects on this Mac's daemon. Tasks in projects on SSH hosts need a bridge between daemons and come in a follow-up spec (global-lead-remote-tasks), which starts after this one merges.

**Model.** Every chat and agent requires a project today. Rather than making `projectId` optional everywhere, the local daemon gets one hidden "global" project row. It has `kind = global` (new column), its path is the user's home folder, and it never appears in project lists, the project filter or the status groups. The global Lead is a kind=chat row in that project. `NewMainChat` and `mainChat(projectId:)` work for it unchanged, so its history and 'New chat' come for free.

**What it can do.** The global Lead uses a new built-in role, `global-lead`. Unlike the project Lead it isn't read-only: Bash, Read, Edit, Write and web tools are available, its working directory is the home folder, and it can cd anywhere. Permission requests go through Saturn's normal flow and show as permission cards in the chat. It has the Lead chat tools: ask_human, draft_spec, create_task, list_tasks, read_chat and message_task, plus a new `list_projects` tool, but not open_worktree or spawn tools.

**Creating tasks.** `draft_spec` gains a `project` parameter (project name or id), which is required in the global chat. The spec card shows the target project. The draft is stored under the global chat, and approving it creates a kind=task row in the target project. That row has `parentChatId` set to the global chat, the target project's sub-lead runs it, and its reports (finished, needs you, ready to merge) post to the global chat and wake the global Lead. The task appears in its own project's sidebar groups like any other task, with a link back to the global chat.

**UI.** The macOS sidebar gets a pinned "Lead" row above all projects, with the sparkles glyph, the subtitle "All projects", the unread and needs-you dot, and the same history menu and 'New chat' as the project rows. Saturn Remote gets the same row at the top of its chats drawer, and the global chat opens with the full chat view.

**Workers.** One developer, because the daemon model, tools, app and web all depend on the new chat kind and protocol. A reviewer and QA check the result.

## Interfaces

- DB migration (AppDatabase): `project.kind TEXT NOT NULL DEFAULT 'project'` (project | global). `AppDatabase.globalProject()` creates on first use and returns the hidden row (name 'All projects', path = NSHomeDirectory(), isOpen = true). Project lists, filters, recent projects and ChatGroup queries exclude kind=global
- Daemon commands: `GlobalChat()` returns the current global main chat, and `NewGlobalChat()` archives it and creates a fresh one (or the existing MainChat / NewMainChat with the global project's id). The exact names and JSON go in the report and are mirrored in web/src/protocol.ts
- Role `global-lead` (built in, overridable in ~/.saturn or app settings): model opus, readOnly false, cwd home, permission mode = the app's default, tools = Bash, Read, Glob, Grep, Edit, Write, WebFetch, WebSearch plus the Lead chat tools
- Handoff tool `list_projects` (global Lead only): returns `[{id, name, path, host}]` for open projects on this daemon
- Handoff `draft_spec`: new `project` property (name or id). It is required when the caller's chat is global and refused with a readable error otherwise. Spec drafts stored for the global chat record their target projectId
- `create_task` from the global chat creates the task in the target project, with parentChatId = global chat id. TaskReport posts to the global chat and wakes the global Lead, as for project main chats
- macOS: `GlobalLeadRow` pinned above the project sections in the sidebar (Saturn/Views/V5), with history menu and New chat; SpecCard shows 'in <project>' for global drafts; TaskParentLink shows 'Lead (all projects)'
- Web: global Lead row at the top of the chats drawer, opening the chat screen; spec card shows the target project

## Out of scope

- Creating tasks in projects on SSH hosts (follow-up spec global-lead-remote-tasks)
- A global Lead on remote daemons
- Several parallel global chats beyond the main chat and its history
- Letting the project Lead create tasks in other projects
- Moving existing chats or tasks between projects

## Acceptance criteria

- [ ] The sidebar shows a pinned 'Lead · All projects' row above every project; clicking it opens the global chat
- [ ] In the global chat, asking 'what's in ~/Downloads' runs a command in the home folder and answers; asking it to edit a file outside any project edits it after the usual permission card is allowed
- [ ] The global project never appears in project lists, the project filter, recent projects, the new-chat picker or the status groups
- [ ] 'New chat' archives the current global chat into its history menu, and the history menu reopens archived global chats
- [ ] Asking the global Lead for a change in project X drafts a spec whose card names project X; approving it creates a task in project X that runs on X's workflow with X's sub-lead
- [ ] That task shows in project X's sidebar groups, links back to the global chat, and its finished, needs-you and ready-to-merge reports land in the global chat and wake the global Lead
- [ ] draft_spec without `project` in the global chat, or with an unknown project, is refused with a readable error listing the open projects
- [ ] Saturn Remote shows the global Lead row at the top of the chats drawer at phone width, and the global chat, its spec cards (with the project name) and task reports work there
- [ ] The project Leads behave exactly as before
- [ ] SaturnCore tests cover the migration, globalProject() exclusion from lists, the global-lead role tools and permissions, list_projects, draft_spec project routing, create_task into another project and report-back; Vitest tests cover the drawer row and project label
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Back up the database and run the migration on a copy. Check that the global project is created, is hidden from every list, and that existing projects and chats are unchanged. Build and launch Saturn. Open the pinned global Lead and ask it to list ~/Downloads and to edit a file in /tmp; allow the permission card. Ask it to add something small in a local project, approve the spec on its card, and confirm the task appears in that project's sidebar group, runs, and reports back into the global chat. Click 'New chat', confirm the old chat moves to history, and reopen it. In Saturn Remote at phone width, open the global Lead, send a message and approve a spec. Run the SaturnCore suite, `npm test` and `npm run build`. Attach light and dark macOS screenshots of the sidebar row, the global chat and a global spec card, and phone-width web screenshots.
