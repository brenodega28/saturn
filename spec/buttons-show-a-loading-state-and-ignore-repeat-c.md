---
title: Buttons show a loading state and ignore repeat clicks while their action runs
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: macOS Dev, reason: "Pending tracker in DaemonConnection, ActionButton in SaturnUI, and every macOS command button switched to it (~25 views)", model: opus}
  - {role: developer, name: Web Dev, reason: usePendingAction hook and the Saturn Remote buttons that lack a busy state; owns web/ only, model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks no command button was missed and keys can't get stuck pending", model: opus}
  - {role: qa-tester, name: QA, reason: "Double-click tests end to end, suites for touched areas, screenshots", model: sonnet}
owner: ""
linked_runs: [89]
created: 2026-12-11
brief: "Every button that sends a daemon command shows a spinner and is disabled from the click until the daemon answers, so a second click can't send the same command again. This covers the macOS app and Saturn Remote."
---

## Summary

Most macOS actions go through `DaemonWorkspace.dispatch` → `DaemonConnection.perform`, which fires a Task and returns at once. The button never learns that the command is in flight, so it stays enabled until live state changes, and users click it again. That re-sends Approve & merge, Start run, answers, Retry and so on. The fix adds one shared in-flight tracker keyed by action (for example `approve:<runId>`) and a reusable `ActionButton` that shows a small spinner and disables itself while its key is pending. A repeat call with the same key while it is pending is a no-op, so a double click sends exactly one command even without the button. The key stays pending until the daemon replies, success or failure. On failure the existing error banner shows and the button re-enables. Saturn Remote gets the same pattern: a `usePendingAction` hook, or the existing `busy` state in `ui.tsx`, applied to every button that sends a command and lacks one. Two builders, split by area. macOS + SaturnCore owns `Saturn/`, `Packages/SaturnUI` and `Packages/SaturnCore/.../DaemonConnection.swift`. Web owns `web/` only. Neither changes the protocol, so they can't interfere.

## Interfaces

- SaturnCore `DaemonConnection`: `pendingActions: Set<String>` (observable) and `perform(_ failureTitle:, key: String?, _ command:)`. With a key, a call is dropped while that key is pending, and the key is removed when the send completes or throws.
- App `DaemonWorkspace.dispatch(_:key:_:)` and `isPending(_ key: String) -> Bool`. Action methods (approve, resolveApproval, startProposal, rejectProposal, answerQuestion, answerPermission, retryStep, pause/resume/cancel, sendChangesBack, rerateRepo, finish/reopen, new chat, approveSpec) pass a stable key built from the target id.
- SaturnUI `ActionButton(title, key, role/style, action)`: shows a ProgressView in place of (or beside) the label and is `.disabled` while `workspace.isPending(key)`. Existing button styles are kept.
- Web: `usePendingAction()` hook (or an extension of the existing busy helper in `ui.tsx`) returning `[run, pending]`. `run` ignores calls while one is pending and clears it when the command's promise settles.

## Out of scope

- Optimistic UI updates (hiding cards before the daemon confirms)
- Changing what any action does or the daemon protocol
- Text fields and the chat composer send button (already handled)
- Navigation-only buttons that don't send commands

## Acceptance criteria

- [ ] Every macOS button that sends a daemon command shows a spinner and is disabled from click to daemon reply. At least: Approve & merge, Request changes (approval card and Changes view), spec card Approve, Start run / Reject / Dismiss on proposals and setup proposals, question answer options, permission Allow/Deny, Retry step, Retry Once More, Pause / Resume / Stop run, Pause all, Re-rate repo, Finish / Reopen chat, New chat / New task, Approve spec (Project overview), Retry setup, and project connect/disconnect.
- [ ] Calling the same keyed action twice while the first is pending sends one command (unit test in SaturnCore on `DaemonConnection` with a slow fake client).
- [ ] When a command fails, the key is cleared, the button re-enables and the existing error banner appears (unit test).
- [ ] Buttons whose result removes the card (approve, answer) stay disabled until the card disappears or the command fails, with no flash back to enabled in between.
- [ ] Saturn Remote: question answer options, Retry reconnect, New chat, the General chat button and any other command-sending button without a busy state show a pending state and ignore repeat clicks. Vitest covers a double click sending one command.
- [ ] No protocol change; `web/src/protocol.ts` unchanged.
- [ ] Buttons removed by tasks 153/155 (plan approval card, workflow picker) are not touched if already gone on main when the builder starts.

## Verification

`swift test --package-path Packages/SaturnCore --filter DaemonConnection` (with timeout) covers deduplication and failure clearing. `swift test --package-path Packages/SaturnUI`. `xcodegen generate` plus the unsigned agent build. `scripts/render-view` screenshots, light and dark, of an approval card, a question card and a proposal card in their pending state (add pending fixtures). Web: `npm test`, `npm run build`, and `npm run screenshots` at phone width showing a pending answer button. QA, end to end against a demo daemon (`npm run demo`): a rapid double click on an answer or approve sends one command, checked in the daemon log or a fake.
