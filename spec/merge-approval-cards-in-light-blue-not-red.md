---
title: "Merge approval cards in light blue, not red"
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer 1, reason: "Sonnet: a colour token swap in two app views and the web card", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Sonnet: checks the screenshots in both modes", model: sonnet}
owner: ""
linked_runs: [87]
created: 2026-12-11
---

## Summary

The "Approve & merge into main" card uses the pink/red "need" colours (`Tokens.needBackground` and `needLine` in `DecisionCard`; `bg-need` and the "Needs you" pill on web). Red should only mean errors and critical problems. A task waiting for the final merge approval is good news, so its card should use the light-blue, almost white "ready" tokens. The sidebar's Ready to merge stage already uses these (`Tokens.ready`, `readyBackground` and `readyLine`; web `--ready`, `--readyBg`).

This covers every place the final merge approval shows:
- the task chat's ApprovalCard;
- the mirrored approval card in the Commander chat (TaskApprovalCard);
- Saturn Remote's matching cards, where the pill reads "Ready to merge" in the ready tone instead of "Needs you".

Failed or stuck states keep their stuck colour. Questions and other holds are unchanged.

## Interfaces

- `DecisionCard` gains a `tone` (need | ready | stuck), replacing `isStuck: Bool`. The final merge approval (ApprovalCard, TaskApprovalCard) uses `.ready`, which maps to `Tokens.readyBackground`/`readyLine`, with the primary button tinted `Tokens.ready` if it's currently need-coloured
- Web: the final-approval card (and its Commander-chat mirror) in screens/Chat.tsx uses `bg-ready` and a `pill bg-ready tone-ready` reading 'Ready to merge' while open; add `.tone-ready` to styles.css if it's missing

## Out of scope

- Question cards, plan approval (being removed in task 153) and other holds
- Sidebar stage colours
- Failure and stuck colours

## Acceptance criteria

- [ ] The Approve & merge card in a task chat and its mirror in the Commander chat use the light-blue ready background and border in light and dark, never the pink need colours
- [ ] When Finish fails, the card switches to the stuck colour as today
- [ ] Saturn Remote's approval cards use bg-ready with a 'Ready to merge' pill at phone width
- [ ] Light and dark render-view screenshots of ApprovalCard and TaskApprovalCard, and a phone-width web screenshot, are attached; the unsigned xcodebuild and web npm test and npm run build pass

## Verification

1. Render ApprovalCard and TaskApprovalCard with `scripts/render-view` in light and dark, in the open and failed states.
2. Take the web screenshot of the approval card at phone width in `npm run demo`.
3. Run the unsigned build and the web tests and build.
