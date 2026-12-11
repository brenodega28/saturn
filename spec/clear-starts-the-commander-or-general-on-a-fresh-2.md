---
title: /clear starts the Commander or General on a fresh session
status: in-progress
version: 1
workers:
  - {role: developer, name: Saturn Dev, reason: "One builder: the daemon command, migration, session reset, macOS and web UI all hang on one protocol, so splitting would make them depend on each other", model: opus, model_reason: "Touches the engine, a DB migration and the daemon protocol across three areas"}
  - {role: code-reviewer, name: Reviewer, reason: "Reviews the branch against the spec, especially the mid-turn stop, the session reset and the hidden-message query", model: sonnet, model_reason: "Review of a medium-sized, well-specified diff"}
  - {role: qa-tester, name: QA, reason: Tests /clear end to end through the daemon and web client and takes the screenshots, skills: [qa-engineer], model: sonnet, model_reason: Runs scripted flows and the targeted suites}
owner: ""
linked_runs: [92]
created: 2026-12-11
brief: "Typing /clear in a Commander or General chat immediately stops any answer in progress, hides the old messages and restarts the agent on a blank session. The hidden messages stay in a Cleared history you can open from the chat."
---

## Summary

Add a /clear slash command to the pinned Commander chat of each project and to General chats, on macOS and in the web client. It runs straight away with no confirmation. If the agent is mid-turn, Saturn stops that turn first, as /stop does, and then clears. The daemon stamps every current message in the chat as cleared, so it stays in the database but leaves the visible thread. It stops and discards the owner agent's session (sessionId = nil, no ContextRollover handoff), so the next message starts a new Claude session with no old conversation. The agent still has its normal tools (list_tasks, read_chat), so it can look up tasks and their chats when asked. A short "Chat cleared" note marks the fresh start. Each clear makes a section in a "Cleared history" view that opens from the chat. The view is read-only and newest first, with each section headed by when it was cleared. Tasks, specs, drafts, the merge queue, pending approvals and anything else the chat created are untouched, and so are open tasks' Pilots. Logic lives in SaturnCore, following the /onboarding pattern (host command → daemon command → ChatSession). The app and web client only render the result.

## Interfaces

- Daemon command `chat.clear` with args `{ chatID: number }`, returning `ChatReply` (the updated chat). It is refused, with an error the composer shows, for chats that aren't a project's Commander chat or a General chat
- Daemon command `chat.clearedHistory` with args `{ chatID: number }`, returning `{ sections: [{ clearedAt: string, messages: ChatMessage[] }] }` newest first
- DB migration: nullable `clearedAt` on chat messages; the normal thread query returns only messages where it is null
- ChatSession.clear(chat:now:): stops any turn in progress, stamps the messages, adds a `Chat cleared` note, then resets the owner session to a fresh one with no handoff turn
- Slash command `/clear` ("Start this chat fresh; old messages move to Cleared history") in Saturn `SlashCommand.hostCommands` and web `SLASH_COMMANDS`, offered only in Commander and General chats
- web/src/protocol.ts mirrors CLEAR_CHAT = 'chat.clear' and CLEARED_HISTORY = 'chat.clearedHistory' with their types
- A `Cleared history` entry in the chat header or menu (macOS and web), shown only when the chat has cleared messages, which opens a read-only list

## Out of scope

- /clear in task Pilot chats or other chats
- Deleting messages permanently or restoring cleared messages back into the thread
- Changing context-rollover behaviour or /compact
- Clearing anything other than messages and the agent session: tasks, specs, merge queue, approvals and Pilots stay as they are
- Searching inside the Cleared history

## Acceptance criteria

- [ ] Typing /clear and sending it in a Commander chat empties the visible thread at once, with no confirmation, apart from a single `Chat cleared` note
- [ ] The same works in a General chat; in a Pilot chat /clear is not suggested and is refused if sent
- [ ] /clear while the agent is mid-turn stops that turn and then clears; no output from the stopped turn appears after the `Chat cleared` note
- [ ] After /clear, the next message starts a new agent session: no old messages and no rollover note are in its first turn, and the old sessionId isn't resumed
- [ ] After /clear, the agent can still call list_tasks and read_chat and gets the same results as before
- [ ] Cleared messages stay in the database and show in Cleared history, grouped by clear and newest first, on macOS and web
- [ ] Clearing twice makes two separate sections in Cleared history
- [ ] The Cleared history entry is hidden when the chat has never been cleared
- [ ] Tasks, pending approvals, spec drafts and the merge queue are the same before and after /clear
- [ ] Unit tests cover ChatSession.clear (including mid-turn), the migration, the thread query that hides cleared messages, and clearedHistory grouping; web tests cover the slash suggestion, sending chat.clear and the Cleared history view
- [ ] Screenshots: macOS light and dark of the cleared chat and the Cleared history view (scripts/render-view); web at phone width

## Verification

Run the targeted SaturnCore suites (ChatSession, composer completion, migrations, daemon commands) under timeout, and `npm test` and `npm run build` in web/. Build the unsigned app. Through the daemon or `npm run demo`, send messages to a Commander chat with a fake claude, then send /clear. Check that the thread shows only the note, that the next turn launches without --resume and without old text, and that chat.clearedHistory returns the old messages. Send /clear during a slow fake turn and check the turn stops and nothing from it shows after the note. Repeat for a General chat and check that a Pilot chat refuses it. Attach render-view screenshots in light and dark, and web screenshots at phone width.
