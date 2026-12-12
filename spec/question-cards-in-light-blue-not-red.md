---
title: "Question cards in light blue, not red"
status: done
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer Question Colour, reason: "Swaps the tokens in QuestionCard.swift and the web QuestionCard, plus screenshots", model: sonnet, model_reason: A few lines in two files}
  - {role: code-reviewer, name: Reviewer, reason: Checks only the question card changed colour, model: sonnet, model_reason: Tiny diff}
  - {role: qa-tester, name: QA, reason: "Builds and renders both clients' screenshots", model: sonnet, model_reason: Targeted checks only}
owner: ""
linked_runs: [103]
created: 2026-12-11
brief: "The question card in chats uses the light blue \"ready\" colours that merge approval cards use, not the red \"needs you\" colours, on the Mac and in the web client."
---

## Summary

Agent questions are routine prompts, not alarms, but the question card still uses the red "need" tokens. On macOS, `Saturn/Views/Chat/QuestionCard.swift:38-50` uses `Tokens.need` for the "Question" label, `Tokens.needBackground` for the fill and `Tokens.needLine` for the border. On the web, `web/src/screens/Chat.tsx` QuestionCard uses `bg-need` on the card and `bg-need tone-need` on its "Needs you" pill. Task 157 already moved merge approval cards to the light blue ready tokens (`Tokens.ready / readyBackground / readyLine`, and `--ready / --readyBg / --readyLine` on the web). This change swaps the question card to those same tokens. It's one small task for a single builder: two files plus their fixtures and screenshots. No logic or protocol changes.

## Interfaces

- macOS QuestionCardContent: Tokens.need → Tokens.ready (label), Tokens.needBackground → Tokens.readyBackground, Tokens.needLine → Tokens.readyLine
- Web QuestionCard: card class bg-need → bg-ready (with the ready border if merge approval cards use one), pill bg-need tone-need → bg-ready tone-ready

## Out of scope

- Sidebar "needs you" badges, counts and the Needs you filter stay red
- Stuck, failure and permission cards keep their colours
- Any change to how questions are answered

## Acceptance criteria

- [x] On macOS, the question card's "Question" label, background and border use the ready (light blue) tokens in light and dark mode
- [x] In the web client, an open question card and its pill use the ready colours
- [x] Merge approval cards and question cards look the same colour family side by side
- [x] Nothing else that uses the need tokens changes
- [x] Screenshots: QuestionCard light and dark via scripts/render-view; the web question card at phone width via npm run screenshots; `npm test` and `npm run build` pass, and the unsigned app build succeeds

## Verification

Run `scripts/render-view --view QuestionCardContent` (or the question card fixture) in light and dark, and compare it with the merge approval card fixture. In `web/`, run `npm test`, `npm run build` and `npm run screenshots`, then check the question card at phone width. Run `xcodegen generate` and the unsigned agent build.
