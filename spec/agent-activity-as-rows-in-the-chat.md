---
title: Agent activity as rows in the chat
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer 1, reason: Rewrites the activity rendering in the macOS app and web client together so both match the mockup, model: sonnet, model_reason: "Small UI change in a handful of files, no engine or protocol work"}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks both clients against the spec and the mockup layout, model: sonnet, model_reason: Short UI-only diff}
  - {role: qa-tester, name: QA Tester, reason: "Runs web tests, the unsigned build and takes light/dark and phone-width screenshots", skills: [qa-engineer], model: sonnet, model_reason: Targeted suites and screenshots only}
owner: ""
linked_runs: [94]
created: 2026-12-11
brief: "Agent activity in a task chat stops being a boxed card and becomes plain rows in the chat: a small grey name line with the agent's face, then one row per action (Edited 3 files, Ran tests…) that opens to show its tool calls."
---

## Summary

Today each agent's activity in a task chat is an `ActivityLineRow` (macOS, `Saturn/Views/Chat/RequestChat.swift`) / `ActivityLine` (web, `web/src/screens/Chat.tsx`): a rounded, filled, bordered card whose header reads "Agent · summary" and whose expanded body lists every action label in bold with its tool calls beneath. Following the user's attached mockup, the activity is drawn directly in the chat with no card background, border or padding box. Each activity line starts with a small grey name line (the agent's avatar face plus its name, secondary text colour) and below it one row per action from `line.actions`, in order. Every action row is a disclosure: a status glyph (spinner while that action's tools are still running, check when done, ✕ count when any of its tools failed), the action label ("Edited 3 files", "Ran tests"…) and a chevron; clicking it expands just that row to list its tool calls (`line.tools(for:)` / `tools.filter(actionKeys)`) in the existing monospaced style. Rows are collapsed by default and open independently. "Open transcript" stays available as a small link after the last row. Data, protocol and daemon are unchanged: this is a rendering change in the macOS app and the web client only.

## Interfaces

- macOS: `ActivityLineRow` in `Saturn/Views/Chat/RequestChat.swift` is rewritten (may move to its own file `Saturn/Views/Chat/ActivityRows.swift`) as a name line + `ActivityActionRow(action:tools:)` per action, each with its own expanded state
- Web: `ActivityLine` in `web/src/screens/Chat.tsx` rewritten the same way with an `ActivityActionRow` component; `.activity-line` card styles in the web CSS replaced by flat row styles
- No change to `TaskActivityLine`, `ActivityAction`, `ActivityToolCall`, `SaturnProtocol.swift` or `web/src/protocol.ts`
- `tools/render-view/Sources/Tool/Fixtures.swift`: a fixture for the activity rows (running line with one failed tool, finished line, one row expanded)

## Out of scope

- Changing how actions are grouped, labelled or counted (`TaskActivity.swift`)
- Daemon, protocol or feed changes
- Commander/General chat transcripts and the agent transcript view
- The live 'currently doing' line at the bottom of the web chat

## Acceptance criteria

- [ ] In a task chat, agent activity has no card background, border or rounded box on macOS and web; it sits directly in the chat column
- [ ] Each activity line starts with a small grey name line showing the agent's avatar face and name
- [ ] Every action of the line (each label that used to be bold) is its own row under the name line, in the same order as `line.actions`
- [ ] Each action row shows a running spinner while any of its tools is unfinished and the line is running, a check when done, and a ✕ with the failure count when any of its tools failed
- [ ] Clicking an action row expands only that row to list its tool calls (target, or tool name if empty) with failed ones marked; clicking again collapses it; rows start collapsed
- [ ] An 'Open transcript' link still opens the agent's transcript on macOS and its agent page on web
- [ ] Keyboard and VoiceOver/screen-reader: each action row is a button announcing label, state (working/done/failed count) and expanded/collapsed
- [ ] Light and dark macOS screenshots via `scripts/render-view` and phone-width web screenshots via `npm run screenshots` match the mockup's layout
- [ ] `swift test --package-path Packages/SaturnUI` (if touched), the unsigned app build and `npm test` / `npm run build` in `web/` pass; web unit tests cover expand/collapse per row and the failure count

## Verification

Generate the project and run the unsigned agent build; render the new activity fixture with `scripts/render-view` in light and dark (collapsed, one row expanded, running with a failure). In `web/`, run `npm test`, `npm run build` and `npm run screenshots`, and check the phone-width chat screenshot shows flat rows under a grey name line. Compare both against the user's mockup.
