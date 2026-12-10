---
title: "Clickable task links in notes, and a queued indicator on unsent messages"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the note links and the queued message ids across SaturnCore, the macOS chat and the web chat, since both fixes touch the same views", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the branch against the spec and the protocol mirror in web/, model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: "Uses the app and Saturn Remote to check the links and the queued indicator, and takes the screenshots", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [67]
created: 2026-12-10
---

## Summary

Two small chat fixes, in the macOS app and Saturn Remote.

**1. Clickable task links.** Task notes such as "Created task “…” — saturn://chat/137" and the "Task “…” finished — saturn://chat/…" reports are `.note` messages (TaskReport.createdNote / note). The app renders them with ChatNote, which uses a plain Text, so the link isn't clickable. ChatNote will run its text through the existing `MarkdownText.linkingChatLinks`, so `saturn://chat/<id>` (with optional `?message=`) becomes a link. The window's existing ChatLink OpenURLAction then opens that task's chat. On the web, the `note-line` will turn saturn://chat links into in-app links that open that chat in Saturn Remote.

**2. Queued indicator.** When you send a message while the Lead is mid-turn, the daemon saves your bubble right away. The prompt waits in `AgentSession.queuedTurns` until the current turn ends, and today nothing shows that it hasn't been read yet. Each queued turn will carry the id of the LeadMessage it came from. The live session state will expose those ids (for example `queuedMessageIds: [Int64]` on LiveAgentSession, next to the existing `queuedMessages`). The chat will mark those user bubbles with a small "Queued" indicator (clock icon and a muted label under the bubble) until the turn that carries them starts. Then the mark disappears. This works in the main Lead chat and in task chats.

**Workers.** Both fixes touch RequestChat.swift and web Chat.tsx, so they go in one task with one developer. A reviewer and QA check the result. Tasks 135 (spec card) and 136 (activity lines) are also editing RequestChat.swift and Chat.tsx, so expect a small rebase when the later one merges.

## Interfaces

- macOS ChatNote (Saturn/Views/Lead/RequestChat.swift): renders `MarkdownText.linkingChatLinks(AttributedString(text))`; saturn:// links are styled with Tokens.link and open through the existing ChatLink OpenURLAction
- Web note rendering (web/src/screens/Chat.tsx): saturn://chat/<id>[?message=<mid>] in a note becomes a button or link that opens that chat in Saturn Remote; other text stays plain
- SaturnCore AgentTurn: optional `messageId: Int64?`, set by LeadChat when it queues a user message's prompt
- Live state: `queuedMessageIds: [Int64]` on the live agent session (SaturnCore LiveAgentSession / LiveState), mirrored in web/src/protocol.ts; the developer states the exact field name and JSON shape in the report
- macOS RequestBubble: a `isQueued` flag that shows a clock icon and a 'Queued' label in Tokens.text3 under the bubble, with accessibility label 'Queued, not read yet'
- Web user bubble: the same 'Queued' indicator

## Out of scope

- Cancelling or editing a queued message
- A queued indicator for messages typed into a non-Lead agent's session view
- Changing the note text or the TaskReport format
- Making other plain-text surfaces (step events, run cards) link-aware

## Acceptance criteria

- [ ] In the main Lead chat, the 'Created task “…” — saturn://chat/<id>' note shows the link styled as a link, and clicking it opens that task's chat
- [ ] Task report notes ('… finished', '… needs you') link the same way
- [ ] In Saturn Remote, the same notes have a tappable link that opens the task's chat
- [ ] Sending a message while the Lead is mid-turn shows the user bubble with a 'Queued' indicator straight away
- [ ] The indicator disappears as soon as the Lead's turn that carries that message starts, with no reload
- [ ] A message sent while the Lead is idle never shows the indicator (or only for a moment)
- [ ] Several messages queued in a row are each marked, and each loses its mark when it is delivered
- [ ] Saturn Remote shows the same queued indicator at phone width
- [ ] The protocol change is mirrored in web/src/protocol.ts
- [ ] SaturnCore unit tests cover the message id on queued turns and the live queuedMessageIds; Vitest tests cover the note link parsing and the queued indicator
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Run the SaturnCore suite, `xcodegen generate && xcodebuild -scheme Saturn build`, and `npm test` and `npm run build` in web/. Launch Saturn and open a project's main Lead chat. Click the saturn://chat link in an existing "Created task" note and check that the task chat opens. While the Lead is answering, send two more messages: both bubbles show "Queued", and each loses the mark when the Lead picks it up. Send a message while the Lead is idle and check that no lasting mark appears. Repeat in a task chat. Open Saturn Remote at phone width, tap a task link in a note, and check that queued messages show the indicator there too. Attach light and dark macOS screenshots and phone-width web screenshots.
