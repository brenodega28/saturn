---
title: "Chat side bar: project overview for Commander, spec progress for tasks"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Adds the project.originStatus, project.push and run.criteria daemon commands with tests", model: opus, model_reason: Daemon protocol and git operations}
  - {role: developer, name: Mac Commander Dev, reason: Builds CommanderPane and routes the side bar by chat kind, model: sonnet, model_reason: UI work against the frozen commands}
  - {role: developer, name: Mac Task Dev, reason: "Rebuilds TaskPane with the criteria checklist, live workers, file changes and checks with thumbnails", model: sonnet, model_reason: UI work against the frozen commands}
  - {role: developer, name: Web Dev, reason: "Mirrors both layouts and the new commands in Saturn Remote's details drawer", model: sonnet, model_reason: Web client UI against the frozen JSON shapes}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the protocol mirror, push safety and that each pane matches the spec", model: opus, model_reason: Cross-area review that includes a push path}
  - {role: qa-tester, name: QA, reason: "Runs the suites and builds, and screenshots both panes on Mac and web", model: sonnet, model_reason: Targeted checks}
owner: ""
linked_runs: [159, 161]
created: 2026-12-13
brief: "The right side bar's Task tab changes with the chat. In a Commander or General chat it becomes a project overview: tasks by state, merge queue, local main vs origin with a Push button, and spend. In a task chat it shows progress against the spec: an acceptance-criteria checklist, live workers, changed files, and checks with review pins and screenshots."
---

## Summary

The side bar's Task tab (`TaskPane`, Saturn/Views/MainWindow/Sidebar/ChatSideBarTaskPane.swift, chosen in ChatSideBarView.swift) shows the same panel in every chat. In the Commander chat, branch, Changes, Checks, Workers and "Review changes" are always empty. Split it by chat kind.
(A) Commander/General chats get a new `CommanderPane`, in this order:
1. Tasks grouped Needs you, Running (with the current step or activity, for example "Checker 28 · Ran tests"), Ready to merge, and Finished (not closed). Each row opens the task chat. The General lists tasks across projects with the project name.
2. Merge queue: order, state and conflict files, with Remove and drag or up/down reorder, using the existing merge-queue commands.
3. Main vs origin: "N commits not pushed / M behind", the upstream name, and the last 5 commits on the base branch, plus a Push button that confirms first. Not shown for the General.
4. Spend today and this week for the project, plus plan-limit bars, reusing the sidebar spend data.
5. A compact Run app card at the bottom.
There is no "Review changes" button and there are no empty Changes, Checks or Workers sections here.
(B) Task chats keep `TaskPane`, in this order: heading and stage bar, then an Acceptance criteria checklist. It shows each spec criterion with pass ✓, fail ✕, not verified ! or pending ○, from `SpecCriteria.report` over the latest verdicts, and the evidence expands on click. Then a live Workers list: each worker's model, current command, elapsed time and cost, with "No workers yet" only before planning. Then Changes: the files with +/− counts, where clicking a file opens its diff. Then Checks: open review pins first, then tests, build and screenshots, with screenshot thumbnails inline that open full size. Branch and Run app stay. "Review changes" stays for task chats.
Saturn Remote's DetailsDrawer gets the same two layouts. On the web, pushing is the same confirm-then-command flow, and screenshots show as thumbnails.
Four builders on distinct files, against the frozen daemon commands below. Engine owns Packages/SaturnCore (new commands and tests). Mac Commander owns a new Saturn/Views/MainWindow/Sidebar/ChatSideBarCommanderPane.swift and the switch in ChatSideBarView.swift. Mac Task owns ChatSideBarTaskPane.swift and WorkerRoster.swift. Web owns web/src (DetailsDrawer.tsx, new components, protocol.ts mirror and tests). The UI builders stub the new commands until the engine branch merges.

## Interfaces

- Daemon command `project.originStatus` {projectId: Int64} → {branch: String, upstream: String?, ahead: Int, behind: Int, recent: [{sha: String, subject: String, date: ISO8601}], checkedAt: ISO8601, error: String?}. It runs `git fetch` at most once a minute per project, and errors come back in `error`, not as a failure
- Daemon command `project.push` {projectId: Int64} → {ok: Bool, output: String}. It pushes the base branch to its upstream, runs only on an explicit user click, and is not available to agents as a tool
- Daemon command `run.criteria` {runId: Int64} → [{criterion: String, status: "pass"|"fail"|"notVerified"|"pending", evidence: String?}], with `pending` when no verdict exists yet (SpecCriteria.latest returns nil)
- web/src/protocol.ts mirrors PROJECT_ORIGIN_STATUS='project.originStatus', PROJECT_PUSH='project.push' and RUN_CRITERIA='run.criteria' with the shapes above
- Mac: `CommanderPane(project:chat:)` is shown by ChatSideBarView's .task tab when `!chat.isTask`; `TaskPane` only when `chat.isTask`

## Out of scope

- Changing the Project and Log side bar tabs
- New spend accounting; only existing spend data is reused
- Force push, pulling or rebasing from the side bar

## Acceptance criteria

- [ ] In a Commander chat on the Mac, the side bar's first tab shows Tasks grouped Needs you / Running / Ready to merge / Finished, with live step text for running tasks, and clicking a row opens that task
- [ ] The Commander pane shows the merge queue with state and conflicts, and Remove/reorder work
- [ ] The Commander pane shows commits ahead and behind origin and the last 5 commits. Push asks for confirmation, runs project.push, and the counts refresh to 0 ahead on success. Errors show inline
- [ ] The Commander pane shows today's and this week's spend and plan-limit bars, and a compact Run app card. There is no Review changes button and there are no empty Changes, Checks or Workers sections
- [ ] The General chat shows the tasks and spend sections across projects, without Main vs origin
- [ ] In a task chat, the side bar shows every acceptance criterion with its pass/fail/not verified/pending status, and clicking one reveals the evidence
- [ ] In a task chat, Workers list model, current command, elapsed time and cost live. Changes list files with +/− counts and each opens its diff. Checks show open pins first and screenshot thumbnails that open full size
- [ ] Saturn Remote's details drawer shows the same Commander and task layouts at phone width, including Push with confirmation
- [ ] SaturnCore tests cover originStatus (ahead/behind/no upstream/fetch error), push and run.criteria, including pending. Web tests cover both layouts and Push. The filtered SaturnCore suites, `npm test` and `npm run build` pass, and the unsigned Mac build succeeds
- [ ] Light/dark render-view screenshots of CommanderPane and TaskPane, plus phone-width web screenshots of both

## Verification

Run the filtered SaturnCore suites under timeout, using a temp repo with a bare origin to exercise ahead/behind and push. In web/, run `npm test`, `npm run build` and `npm run screenshots`. Do xcodegen and the unsigned xcodebuild, then render-view fixtures for CommanderPane (tasks in every group, a queue with a conflict, 3 ahead) and TaskPane (mixed criteria statuses, a running worker, pins and screenshots), in light and dark.
