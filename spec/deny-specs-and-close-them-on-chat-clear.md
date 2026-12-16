---
title: Deny specs and close them on chat clear
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "Changes clear, adds chat.denySpec and the denied status, makes approve and create_task refuse denied specs, and writes the tests in SaturnCore", model: opus, model_reason: Engine and daemon protocol work}
  - {role: developer, name: UI Dev, reason: "Adds the Deny button and Denied label to the macOS spec card and the web spec card, mirrors the protocol in web, and takes the screenshots", model: sonnet, model_reason: Small UI change built against the frozen contract}
  - {role: code-reviewer, name: Reviewer, reason: Checks both branches against the spec and the frozen contract, model: sonnet, model_reason: A focused review of a small diff}
  - {role: qa-tester, name: QA, reason: "Tests clear and deny end to end through the daemon, the app build and the web client", model: sonnet, model_reason: Runs the targeted suites and takes screenshots}
owner: ""
linked_runs: [166]
created: 2026-12-15
brief: "Clearing a chat now closes its open spec cards instead of keeping them, and each spec card gets a Deny button that closes the spec and stops it from becoming a task."
---

## Summary

Today `clearChatMessages` in `Packages/SaturnCore/Sources/SaturnCore/Pipeline/ChatClear.swift` keeps open and starting `specDraft` cards uncleared, so old specs stay after a clear. Change this so a clear marks every open spec card in the chat as denied: the card's status becomes `denied`, its spec draft file's status becomes `rejected`, and the card is cleared like other messages. Open run proposals, setup proposals and pending permission cards keep their current behaviour. Also add a daemon command `chat.denySpec` and a Deny button on the spec card in the macOS app (`Saturn/Views/Chat/SpecCards.swift`) and in the web client (`web/src/components/ThreadRow.tsx`). Denying does the same thing to one spec (picked by draftID when the chat has several) and posts a short note to the chat's agent, such as "The user denied the spec “<title>”. Don't create a task from it." Denied specs can't be approved or turned into a task: `chat.approveSpec` and the `create_task` handoff both refuse them with a clear error. There are two builders. Builder 1 owns SaturnCore, meaning the engine, the daemon command and tests. Builder 2 owns the app view and the web client. They don't touch the same files and both build against the frozen contract below.

## Interfaces

- Daemon command `chat.denySpec`, args `{ chatID: number, draftID?: string }` with draftID left out meaning the chat's only or latest open spec, response empty. Swift: `ChatCommands.DenySpec` (name "chat.denySpec", chatID: Int64, draftID: String?)
- `ProposalStatus` gains `case denied` (JSON "denied"), mirrored in `web/src/protocol.ts`
- A denied spec draft's SpecDocument status is `rejected`
- macOS app: `DaemonWorkspace.denySpec(for: Chat, draftId: String?)` and `ActionKey.denySpec(_:)`. The spec card shows a `Deny` button (secondary/destructive style, help text "Close this spec without starting a task") next to Approve while the card is open, and a status label "Denied" when card.status == .denied
- web: `commands.denySpec(chatID: number, draftID?: string)` sends 'chat.denySpec'. The web SpecCard shows a Deny button while the card is open and "Denied" afterwards

## Out of scope

- A Deny control inside the Lavish spec review page
- Changing how clear treats run proposals, setup proposals or permission cards
- Undoing a deny (the agent can draft a new version of the spec instead)

## Acceptance criteria

- [ ] Clearing a main chat with an open spec card marks that card `denied`, sets its draft status to `rejected` and moves it into cleared history, so the chat shows no open spec afterwards
- [ ] Open run proposals, setup proposals and pending permission cards still survive a clear as they do today
- [ ] `chat.denySpec` sets the card to `denied` and the draft to `rejected`, and targets the right spec by draftID when the chat has several drafts
- [ ] After a deny, the chat's agent gets a note saying the spec was denied and shouldn't become a task
- [ ] `chat.approveSpec` and the `create_task` handoff refuse a denied spec with a clear error
- [ ] The macOS spec card shows Deny next to Approve while open, then shows "Denied" with no action buttons
- [ ] The web spec card shows Deny while open and "Denied" after denying
- [ ] SaturnCore unit tests cover clear-closes-spec, deny, deny by draftID and approve-after-deny refusal. The web tests cover the Deny button sending chat.denySpec
- [ ] The SaturnCore suites touched and `npm test`/`npm run build` in web/ pass, and the app builds unsigned

## Verification

Run the SaturnCore suites for ChatClear, the spec lifecycle and approval, filtered and under timeout, plus web `npm test` and `npm run build`, then the unsigned xcodebuild. Through the daemon: draft a spec in a main chat, call chat.denySpec and confirm the card status, the draft status, the agent note and that approve is refused. Draft another spec, clear the chat and confirm the spec is closed. Take screenshots of the denied and open spec cards with scripts/render-view (light and dark) and with npm run screenshots (phone width).
