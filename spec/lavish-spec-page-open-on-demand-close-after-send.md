---
title: "Lavish spec page: open on demand, close after sending"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: macos-app-builder, name: App Dev, reason: "Removes the auto-open, adds the specFeedbackSent event and its broadcast, and auto-closes the spec tab", model: opus}
  - {role: code-reviewer, name: Reviewer, reason: Reviews the branch against this spec and pins defects, model: opus}
  - {role: qa-tester, name: QA, reason: "Runs the app end to end, takes light and dark screenshots and runs the suites", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [57]
created: 2026-12-05
---

## Summary

Today, when the Lead drafts a spec, the app opens the Lavish spec page tab on its own (`DaemonWorkspace.specDrafted` → `openSpecTab`). This change stops that. The spec card in the chat already has an "Open spec" button, and it becomes the only way to open the page. The daemon still starts the Lavish session in the background, so the page is ready when the user clicks. When the user sends their notes to the agent from the page (feedback is delivered) or approves from it, the app closes that spec tab by itself. The daemon broadcasts a new event that says the page's notes were sent, and the app closes every open spec tab for that chat, both when it gets that event and when it gets the existing `specReviewEnded` event. One builder does the work because the core change is a single event plus one broadcast, and the app depends on it.

## Interfaces

- SaturnProtocol `DaemonEvent`: new case `specFeedbackSent(taskId: Int64)`
- SaturnHost+Specs: broadcast `.specFeedbackSent` after `SpecReviews.received` delivers notes or an approval for a chat
- DaemonWorkspace.specDrafted: refreshes the chat only and no longer calls `openSpecTab`
- DaemonWorkspace: new `closeSpecTabs(chatID:)`, called on `.specFeedbackSent` and `.specReviewEnded`, which closes the open `.spec(path:)` pages for that chat's draft
- MainPages: a helper that closes pages matching a predicate, if no suitable one exists yet
- AgentWorkflowDriver+Specs draft_spec result text: say the page is ready and the user opens it from the spec card, not that it is open

## Out of scope

- Changing Lavish itself (it is vendored)
- Changes to the Saturn Remote web client beyond ignoring or decoding the new event without errors
- Changing the spec card's buttons or layout, other than keeping "Open spec" and "Request changes" as the ways to open the page
- Ending the Lavish session when the tab closes. The session keeps listening, so reopening the page works.

## Acceptance criteria

- [ ] When the Lead calls draft_spec (v1 or a revision), no spec tab opens on its own, and the chat shows the spec card
- [ ] Clicking "Open spec" or "Request changes" on the card opens the Lavish spec page tab, and the page is live (annotations reach the Lead)
- [ ] After the user sends notes to the agent from the Lavish page, the Lead gets the spec feedback message and the spec tab for that chat closes by itself
- [ ] After the user approves from the Lavish page, the run starts and the spec tab closes by itself
- [ ] Spec tabs of other chats stay open when one chat's tab auto-closes
- [ ] After it auto-closes, the user can reopen the page from the card and keep annotating
- [ ] Unit tests cover the new event's encoding and decoding and the broadcast after feedback is delivered. `swift test --package-path Packages/SaturnCore` and `npm test` in web/ pass.

## Verification

Build with `xcodegen generate` and `xcodebuild -scheme Saturn build`, then launch Saturn. In a chat, have the Lead draft a spec and confirm no tab opens. Click "Open spec" on the card, add a note in Lavish and send it to the agent. Confirm the tab closes and the feedback appears in the chat. Reopen the page, approve it and confirm the tab closes and the run starts. Take light and dark screenshots of the chat with the card after the draft and after the tab auto-closes. Run both test suites.
