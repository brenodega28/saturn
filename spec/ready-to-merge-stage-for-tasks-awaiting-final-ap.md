---
title: "\"Ready to merge\" stage for tasks awaiting final approval"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Adds the stage, group and report state in SaturnCore, the tokens and macOS sidebar, and the web mirror in one pass", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the precedence rules, the Swift/TS parity and the colours against the spec", model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: Runs a task to the approval step in the app and Saturn Remote and takes the screenshots, skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [68]
created: 2026-12-10
---

## Summary

When a task's run reaches its final approval step (the "You approve" step before Finish merges and pushes), the run is held with `HoldReason.approval`. Today ChatStage turns every hold into `.needsYou`, so the task shows pink "Needs you", the same as a question or a failure. This change adds a `.readyToMerge` stage for that one case.

**How it looks.** The stage shows as "Ready to merge" in a light blue that is almost white in dark mode, with a darker blue in light mode so it stays readable on white. It also lives in a new "Ready to merge" sidebar group placed above "Needs you". The task's report to the main Lead chat becomes "ready to merge" instead of "needs you". The pinned Lead row shows a light-blue dot for it instead of the pink one; pink still wins when another task really needs you.

**Precedence.** Anything that makes a task stuck or needs-you (failures, loop limits, plan approval, gates, open questions, permissions, open proposals) still takes precedence. A task is ready to merge only when the approval hold is the only thing waiting on you.

**Scope and workers.** The logic goes in SaturnCore and is mirrored in Saturn Remote's chats.ts, so both clients show the same stage, group and colour. One developer builds it, since the app and the web client both depend on the new stage, and a reviewer and QA check it. It touches ChatStage.swift, ChatGroup.swift, TaskReport.swift, Tokens.swift, DaemonWorkspace+ChatList.swift, SidebarGroups.swift, PinnedLeadRow.swift, and web/src/chats.ts and its CSS. Task 137 (amber notice) also adds tokens to Tokens.swift, so expect a trivial rebase there.

## Interfaces

- SaturnCore `ChatStage.readyToMerge`. `ChatStage.of` returns it when the effective hold's reason is `.approval` and nothing else would make the task stuck or needs-you. `needsAttention` stays false for it
- SaturnCore `ChatGroup.readyToMerge`, first in `allCases` and in the sidebar order; `ChatGroup.of(.readyToMerge) == .readyToMerge`; `groupRank` is updated
- SaturnCore `TaskReportState.readyToMerge = "ready-to-merge"`, with the phrase "is ready to merge", posted when a task enters that stage; the main Lead's wake prompt uses the same phrase
- SaturnUI Tokens: `ready` (dark around 0xE3F1FF, light around 0x2F6FB0, or similar with AA contrast), `readyBackground`, `readyLine`
- macOS: ChatStage.title "Ready to merge", color/background from the ready tokens; ChatGroup title "Ready to merge" with the ready title colour; `LeadBadge.readyToMerge`, shown as a light-blue dot on the pinned Lead row when no needs-you report is unread
- Web (web/src/chats.ts and CSS): `'readyToMerge'` added to ChatStage and ChatGroup, GROUPS order starts with it, STAGE_TITLES/STAGE_TONE use a new 'ready' tone, and chatStage() mirrors the Swift rule

## Out of scope

- Changing what the approval step does, or adding a merge button to the sidebar
- Workflows whose approval step isn't followed by a merge (all current workflows end approve → finish)
- Notification sounds or system notifications

## Acceptance criteria

- [ ] A task whose run is held only at the final approval step shows the stage "Ready to merge" in the light-blue ready colour, not "Needs you"
- [ ] Such tasks sit in a new "Ready to merge" sidebar group above "Needs you", with the usual count, collapse toggle and subtask dropdown
- [ ] A task held for plan approval or gates, or with a failed step, open question, permission request or open proposal, still shows Needs you or Stuck
- [ ] When a task reaches that step, the main Lead chat gets a "Task “…” is ready to merge — saturn://chat/<id>" note and the main Lead is woken with the same phrase
- [ ] The pinned Lead row shows a light-blue dot for an unread ready-to-merge report and a pink dot whenever an unread needs-you or failed report exists
- [ ] After approval, the task moves to Finished as before
- [ ] Saturn Remote shows the same stage label, colour and group order at phone width
- [ ] The colour is near-white light blue in dark mode and a readable blue in light mode (WCAG AA for the label text)
- [ ] SaturnCore unit tests cover ChatStage.of for approval-only, approval plus a question, plan approval and stuck cases, the group order and the new report state; Vitest tests cover chatStage() and the group order
- [ ] `swift test --package-path Packages/SaturnCore`, `xcodebuild -scheme Saturn build`, and in web/ `npm test` and `npm run build` pass

## Verification

Run the SaturnCore suite, `xcodegen generate && xcodebuild -scheme Saturn build`, and `npm test` and `npm run build` in web/. Launch Saturn, approve a tiny spec on the small-task workflow, and let it run to the "You approve" step. Check that the task moves to a "Ready to merge" group above Needs you, with the light-blue label, and that the main Lead chat shows a "ready to merge" note and a light-blue dot on the pinned Lead row. Approve it and check that it moves to Finished. Make another task need you (for example, an agent question) and check that it still shows pink in Needs you and that the Lead dot turns pink. Open Saturn Remote at phone width and check the same group and colour. Attach light and dark macOS screenshots of the sidebar and phone-width web screenshots.
