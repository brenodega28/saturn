---
title: Keep chat spend out of Commander and General chats
status: in-progress
version: 1
workers:
  - {role: developer, name: Spend Notice Dev, reason: "One small connected change: the same filter in SaturnCore and the web client, with tests", model: sonnet, model_reason: "Small, well-scoped fix in a handful of files"}
  - {role: code-reviewer, name: Code Reviewer, reason: Fresh-eyes check that only spend notices are hidden, model: sonnet, model_reason: Small diff}
  - {role: qa-tester, name: QA Tester, reason: Checks both clients against the criteria with targeted suites and screenshots, model: sonnet, model_reason: Targeted checks on a small change}
owner: ""
linked_runs: [194]
created: 2026-12-31
brief: "Spend notices such as \"This chat has passed $10\" raised by a task no longer show up in the Commander or General chat. They stay in the task's own chat."
---

## Summary

The user sees a task's "This chat has passed $10" notice in the Commander and General chats and doesn't want it there. An earlier fix (migration v38 and the task-only filter in Usage/ChatSpend.swift) stopped those chats raising their own spend notices, but they still mirror the open cards of their tasks. On macOS the path is ChildTaskCards.of in Packages/SaturnCore/Sources/SaturnCore/Pipeline/ChildTaskCards.swift, which keeps every live item of the task's RequestThread, including spend notices. On the web it is liveItems, used by childTaskCards, in web/src/thread.ts. Leave spend notices out of the mirrored cards in both, recognising them by kind notice plus the milestone titles from ChatSpendWarning, in one small named helper per client. Also, ChatHeading in web/src/screens/Chat.tsx shows costUSD for any chat, so hide it for Commander and General chats.

## Interfaces

- No daemon command, JSON shape or database migration changes

## Out of scope

- Changing when spend notices are raised, their milestones or their wording
- Cost on task rows in the sidebar, run cards, or the Usage and Spend pages

## Acceptance criteria

- [ ] An open spend notice on a task, at any milestone ($10, $25, $50, $75, $100), does not appear in the Commander chat or the General chat that owns the task, on macOS or web, including tasks that belong to a major task
- [ ] A task whose only open item is a spend notice adds no card group to the Commander or General chat
- [ ] The spend notice still appears in the task's own chat and can still be dismissed there on macOS
- [ ] Other task cards (questions, permissions, holds, approvals, failures and notices that are not about spend) still appear in the Commander and General chats, in the same order as before
- [ ] Notices already stored in the database disappear from the Commander and General chats without the user dismissing them
- [ ] The web chat heading shows no cost for Commander and General chats and still shows it for task chats
- [ ] SaturnCore tests in ChildTaskCardsTests and web Vitest tests cover the hidden spend notice, a non-spend notice that still shows, and the web heading

## Verification

Run the ChildTaskCardsTests and UsageAndChatSpendTests suites under timeout, then npm test and npm run build in web/. Attach phone-width web screenshots of a Commander chat whose task has an open spend notice, and of that task's own chat. If a fixture allows it, render the macOS Commander chat in light and dark with scripts/render-view.
