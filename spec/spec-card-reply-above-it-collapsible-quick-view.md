---
title: "Spec card: reply above it, collapsible quick view"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Builds the daemon field, the thread ordering, the macOS card and the web card together, since all three share one data shape", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the branch against the spec, the backward-compatible decoding and the protocol mirror in web/", model: opus}
  - {role: qa-tester, name: QA Tester, reason: Runs the app and Saturn Remote end to end and takes the screenshots, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [64, 73]
created: 2026-12-10
---

## Summary

This change makes two improvements to the spec card in Lead chats, in the macOS app and in Saturn Remote.

**1. Order.** Today a spec card is inserted when the Lead calls draft_spec, partway through its turn. The Lead's reply text is saved only when the turn ends, so the explanation lands under the card. RequestThread (SaturnCore) already holds `.proposal` cards back until the Lead's next reply (`proposalsAwaitingReply`). This change applies the same rule to `.specDraft` cards, so a turn's spec cards appear right after that turn's Lead reply. `web/src/thread.ts` gets the same rule.

**2. Quick view.** draft_spec gets a new optional `brief` field: a 1–2 sentence summary the Lead writes for fast reading. The spec card gains a disclosure, "Quick view", that starts closed. Expanding it shows the brief and the list of acceptance criteria, so the user can approve a small task without opening the full spec page. The brief and the criteria texts are stored in the spec card message's SpecDraftInfo JSON, so both clients render them without reading the spec file. The brief is also saved in the spec's front matter (`brief:`) so it survives revisions.

The daemon, app and web parts share one data shape, so one developer builds all three; a split would leave the web side waiting on the protocol. A reviewer and QA check the result. This change touches Handoff.swift, SpecDocument, LeadMessage/SpecDraftInfo, RequestThread, RequestChat.swift's SpecCard, and web thread.ts and Chat.tsx. The other two drafted specs (PinnedLeadRow.swift and SubtaskDisclosure.swift) don't touch any of these files.

## Interfaces

- draft_spec tool schema (Handoff.swift): new optional property `brief`: string, described as "One or two sentences for the spec card's quick view: what changes, in plain words"
- SpecDocument: new `brief: String`, read from and written to the `brief:` front matter key; an empty brief is omitted
- SpecDraftInfo (LeadMessage.swift): new optional `brief: String?` and `criteriaText: [String]?`, encoded in the card message's JSON text; old messages without them still decode
- RequestThread: `.specDraft` messages are held like `.proposal` messages and placed after the next `.lead` message, or at their own time if no reply follows
- web/src/thread.ts: the same ordering rule for 'specDraft' items; web/src/protocol.ts / SpecInfo: optional `brief` and `criteriaText`
- macOS SpecCard (Saturn/Views/Lead/RequestChat.swift): a "Quick view" disclosure, closed by default, showing the brief and a bulleted criteria list; hidden when both are empty
- Web SpecCard (web/src/screens/Chat.tsx): the same "Quick view" toggle, closed by default, with aria-expanded

## Out of scope

- Changing the Lavish review page
- Making `brief` required, or backfilling briefs for existing spec cards (old cards show only criteria when available, or no quick view)
- The ProposalCard and the other chat cards
- Remembering the quick view's open state across relaunches

## Acceptance criteria

- [ ] When the Lead calls draft_spec and then replies in the same turn, the chat shows the reply first and the spec card directly below it, in both the macOS app and Saturn Remote
- [ ] When the Lead drafts two specs in one turn, both cards appear below that turn's reply, in the order they were drafted
- [ ] A spec card whose turn ended without a reply still appears at its own time
- [ ] draft_spec accepts an optional `brief`; the brief is saved in the spec's front matter and survives a revision that omits it only if the Lead resends it (a resend replaces the whole spec, as today)
- [ ] The spec card shows a "Quick view" disclosure, closed by default; expanding it shows the brief and every acceptance criterion as a list
- [ ] A card with no brief and no stored criteria texts (older cards) shows no quick view and otherwise renders as before
- [ ] The Saturn Remote spec card has the same closed-by-default quick view at phone width, keyboard-accessible with aria-expanded
- [ ] The draft_spec tool description tells the Lead to write the brief in 1–2 plain sentences
- [ ] SaturnCore unit tests cover the RequestThread ordering (reply after card, two cards, no reply) and the SpecDraftInfo/SpecDocument brief round trip; web Vitest tests cover thread.ts ordering and the quick view toggle
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Run the SaturnCore suite, `xcodegen generate && xcodebuild -scheme Saturn build`, and `npm test` and `npm run build` in web/. Launch Saturn, and in a project's pinned Lead chat ask for a small change so the Lead drafts a spec with a brief. Check that the Lead's explanation shows above the spec card. Expand "Quick view" and check that the brief and all the criteria are listed, then collapse it. Ask for two specs in one message and check that both cards sit below the reply. Open an older chat with existing spec cards and check that they render as before. Open Saturn Remote at phone width on the same chat and repeat the ordering and quick view checks. Attach light and dark screenshots of the macOS card (collapsed and expanded) and phone-width screenshots of the web card.
