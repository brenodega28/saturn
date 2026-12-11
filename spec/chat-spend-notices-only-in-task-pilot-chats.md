---
title: Chat spend notices only in task (Pilot) chats
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer 1, reason: One-line query change plus cleanup and tests, model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the query and cleanup, model: sonnet}
owner: ""
linked_runs: [81]
created: 2026-12-10
---

## Summary

`AppDatabase.recordChatSpendWarnings` posts a "This chat has passed $10/$25/…" notice in every open chat, including the Commander and General chats. Those chats run long and accumulate cost by design, so the notice there is noise. Notices should only appear in task chats, where the Pilot and crew run.

The fix limits the warning query to chats with `kind = 'task'` and removes any open spend notices already posted in Commander and General chats. The milestones, the wording and the usage totals stay unchanged.

## Interfaces

- `AppDatabase.recordChatSpendWarnings(at:)` only considers task chats (`task.kind = 'task'`). `chatSpend()` used elsewhere (sidebar/usage) is unchanged
- A one-off cleanup (in the warnings pass or a small migration) deletes or resolves `chatRequest` notices titled 'This chat has passed …' on chats whose kind isn't task

## Out of scope

- Changing the milestones or the notice text
- Budgets or pausing
- Per-chat cost shown elsewhere (usage page, chat list)

## Acceptance criteria

- [ ] A Commander or General chat whose usage passes $10, $25 and so on gets no spend notice; a task chat with the same usage still gets one per milestone, as before
- [ ] Existing spend notices on Commander/General chats no longer show after the daemon starts
- [ ] Unit tests in the ChatSpend/usage suite cover main chat (no notice), General chat (no notice) and task chat (notice), and pass under timeout

## Verification

Run the ChatSpend tests with `timeout 600 swift test --package-path Packages/SaturnCore --filter UsageAndChatSpend`. Then, on a copy of the real database, run the warnings pass and check that no new notices land on kind=chat rows.
