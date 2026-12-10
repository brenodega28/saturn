---
title: Activity lines in task chats
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the SaturnCore classifier and digest, the protocol field, the macOS row and the web row, since they share one data shape", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the branch against the spec, the classifier heuristics and the web protocol mirror", model: opus}
  - {role: qa-tester, name: QA Tester, reason: Runs a real task end to end in the app and Saturn Remote and takes the screenshots, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [65]
created: 2026-12-10
---

## Summary

In a task's chat (kind=task, the sub-lead chat), show compact activity lines between the chat messages. Each line says who did what, in plain terms. For example: "✓ Developer · Edited 4 files · Ran tests · Built the app", or "✓ QA Tester · Ran e2e tests · Took 6 screenshots". The lines cover the task's sub-lead and every agent spawned for the task.

**What a line covers.** One line per agent per stretch between two chat messages. The line keeps updating while the agent works, so a long build stays one or two lines rather than dozens. When the agent is still working, the line shows a spinner instead of the check mark. When a stretch contains a failed tool call, the line shows a failure count badge, as in your screenshot.

**Expanding a line.** Clicking a line expands it inline to show the grouped tool calls behind each action (the commands run, the files edited or read), plus an "Open transcript" link to that agent's full transcript.

**Where the logic lives.** Classification and grouping live in SaturnCore, following the rule that logic lives in SaturnCore. The core builds on the existing ToolKind/ToolGroup grouping in Rendering/TranscriptLayout.swift. The daemon serves the result to both clients over the protocol, so the macOS app and Saturn Remote render the same lines. The main Lead chat doesn't change.

**Workers.** The daemon digest, the app view and the web view share one protocol shape, and the web part can't be built or tested without it, so one developer builds all three. A reviewer and QA check the result. This change touches TranscriptLayout or a new Rendering/TaskActivity.swift, RequestThread, SaturnProtocol, RequestChat.swift (new item rendering), and web thread.ts, Chat.tsx and protocol.ts. The pending spec-card spec also edits RequestThread, RequestChat.swift, thread.ts and Chat.tsx, so run this one after it merges, or expect a small rebase.

## Interfaces

- SaturnCore `ActivityAction` enum with plain labels: edited(files), ranTests, ranE2ETests, builtApp, tookScreenshots(count), checkedScreenshots(count), read(files), searched(count), fetchedWeb(count), ranCommands(count), other(name, count). `label` gives e.g. "Edited 4 files", "Ran tests", "Checked 3 screenshots"
- SaturnCore `ActivityClassifier.action(for: ToolActivity) -> ActivityAction`, a heuristic. Edit/Write/MultiEdit/NotebookEdit → edited. Read of an image file (.png/.jpg/.jpeg/.gif/.heic) → checkedScreenshots. Bash matching unit-test commands (swift test, npm test, vitest, xcodebuild test, pytest, go test, cargo test…) → ranTests. Bash matching e2e (playwright, cypress, `npm run screenshots`, xcuitest, "e2e") → ranE2ETests. Bash matching screenshot capture (screencapture, `npm run screenshots`) → tookScreenshots. Bash matching builds (xcodebuild build, swift build, npm run build, xcodegen) → builtApp. Any other Bash → ranCommands. Grep/Glob → searched. Read of a non-image → read
- SaturnCore `TaskActivityLine { agentId, agentName, role, startedAt, updatedAt, isRunning, failureCount, actions: [ActivityAction], tools: [ToolActivity] (or ids for the expanded detail) }` and `TaskActivity.lines(chat:, messages:, transcripts:) -> [TaskActivityLine]`, which cuts each agent's tool calls into stretches at chat message timestamps and merges actions of the same kind
- RequestThread.Item gains `.activity(TaskActivityLine)`, ordered by the stretch's start time; only produced for kind=task chats
- Daemon protocol: the task-activity lines are added to whatever the clients already receive for a task chat thread (a new command or a field on an existing payload). The exact command name and JSON shape go into the developer's report and are mirrored in web/src/protocol.ts. Live updates arrive while agents work
- macOS: `ActivityLineRow` in the task chat, with a check mark or spinner, the agent name, the action labels joined by " · ", a failure badge and a chevron. Expanding it lists the grouped tool calls per action and shows an "Open transcript" link that opens the agent's transcript tab
- Web: `ActivityLine` in Chat.tsx with the same content at phone width, an aria-expanded toggle, and a link to the agent view if one exists, or else the expanded list only

## Out of scope

- The project's main Lead chat
- Transcript-level 'Thought' lines and the full transcript rendering (the expanded view shows tool calls, not thinking)
- LLM-generated summaries: the labels are deterministic heuristics
- Changing how run step events (StepEvent) render
- Making the classifier configurable per project

## Acceptance criteria

- [ ] In a task chat, the stretch between two chat messages shows one activity line per agent that used tools in that stretch, including the sub-lead
- [ ] Lines use plain labels: a Developer that edited 4 files, ran `swift test` and ran `xcodebuild build` reads "Edited 4 files · Ran tests · Built the app"; a QA agent that ran `npm run screenshots` and read 3 PNGs reads "Ran e2e tests · Took screenshots · Checked 3 screenshots" or similar; an unrecognised shell command counts toward "Ran N commands"
- [ ] Repeated actions of the same kind merge into one label with a count (files are de-duplicated by path)
- [ ] A line updates live while its agent works, shows a spinner while running and a check mark when its stretch ends, and shows a red failure count when any tool call in it errored
- [ ] Clicking a line expands it to show the tool calls grouped under each action (command text, file paths) and an "Open transcript" link that opens that agent's transcript; clicking again collapses it
- [ ] The main Lead chat shows no activity lines
- [ ] Saturn Remote shows the same lines in task chats at phone width, with an accessible expand toggle
- [ ] The protocol change is mirrored in web/src/protocol.ts, and the developer's report states the exact command or field names and the JSON shape
- [ ] SaturnCore unit tests cover the classifier for every action kind and the fallback, the stretch cutting at message timestamps, the merging and counts, and the failure count; Vitest tests cover the web line rendering and toggle
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Run the SaturnCore suite, `xcodegen generate && xcodebuild -scheme Saturn build`, and `npm test` and `npm run build` in web/. Launch Saturn, approve a small spec in the pinned Lead chat, and open the new task's chat. While the developer works, check that its activity line appears, updates live with plain labels (Edited N files, Ran tests, Built the app) and shows a spinner. When the reviewer and QA run, check that each gets its own line, and that QA's line shows screenshot and e2e actions. Send a message in the task chat and check that the next actions start new lines below it. Expand a line, check the grouped commands and files, and use "Open transcript". Make a command fail (for example a failing test) and check the failure badge. Check that the main Lead chat shows no lines. Open the same task chat in Saturn Remote at phone width and repeat the checks. Attach light and dark macOS screenshots (collapsed and expanded) and phone-width web screenshots.
