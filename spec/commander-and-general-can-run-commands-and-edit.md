---
title: "Commander and General can run commands and edit, but delegate code work"
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "Splits the Commander/General permissions and prompts from the Pilot's in SaturnCore and updates the strings.", model: opus, model_reason: Permission and launch engine changes where mistakes affect safety.}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the Pilot and crew stay restricted and that push is still blocked., model: opus, model_reason: Security-sensitive permission review.}
  - {role: qa-tester, name: QA Tester, reason: Runs the touched suites and checks the launched prompts and permissions through the daemon., skills: [qa-engineer], model: sonnet, model_reason: Runs suites against a clear checklist.}
owner: ""
linked_runs: [130]
created: 2026-12-12
brief: "The Commander and the General are no longer read-only. They can run any allowed command and edit files in their working directory, and their prompt tells them to hand code changes, builds and long-running work to tasks. The Pilot, builders and checkers stay as they are."
---

## Summary

Today the Commander (and the General, partly) start with a read-only setup:
- `ClaudeLaunch.readOnlySystemPrompt` says "a read-only agent… You start read-only and never edit, create or delete files here or commit".
- `PermissionsConfig.chatOwnerLevels` sets editFiles and installPackages to never.
- `WriteGuard.for` gives chat owners `.sourceFiles(repo:)`, so writes to tracked files and repo-changing git commands need the user's OK.
- `RoleDefinition.chatOwnerPrompt` says "You never edit code yourself".
- `AgentRuntime+Guides.workGuide` says to change code only after `open_worktree`.
- The role descriptions in `RoleDefinition` end in "Read-only."

This task lifts that restriction for the Commander and the General only. The Pilot shares the chat-owner prompt and profile today, so this task splits them: the Pilot keeps its current read-only behaviour, wording and permissions.

The Commander and General get a non-read-only policy:
- editFiles, runShell and network are allowed.
- installPackages and riskyCommands ask.
- gitPush stays never for the Commander (Saturn blocks push) and keeps the General's current setting.
- The write guard is `.worktree`-style, scoped to their working directory (the project checkout for the Commander, the General's own directory for the General), instead of `.sourceFiles`.
- They start in their normal directory, so `open_worktree` is optional, not required. It stays available for when they want a reviewable branch.

Their system prompt drops every read-only wording and says this instead: "You can run commands and edit files yourself, but you delegate. Anything that changes code, builds the app, runs long suites or takes long goes to a task (create_task in Vibe mode, draft_spec otherwise). Do quick work yourself: reading, inspecting git and history, short queries and commands, small config, docs or environment fixes, and checking on tasks."

Existing user permission profiles saved in `.saturn/permissions` for `commander`/`general` are respected. Only the built-in defaults change. One developer owns this because it is a focused engine change in `Packages/SaturnCore`, plus any Mac/web strings that say the Commander or General is read-only.

## Interfaces

- `PermissionsConfig`: separate default levels for Commander/General (non read-only) vs Pilot (unchanged chat-owner levels); `resolve(for:readOnly:)` / `policy(for:readOnly:repository:)` produce the new policy for `.commander` and `.general`.
- Commander/General agents launch with `readOnly == false` and a write guard scoped to their working directory; `open_worktree` remains in their tools but is optional.
- `ClaudeLaunch`: a non-read-only system prompt for chat owners that can write, used for Commander and General; `readOnlySystemPrompt` still used by Pilot and checkers.
- `RoleDefinition.chatOwnerPrompt` / guides: Commander and General get delegation guidance instead of 'You never edit code yourself'; Pilot text unchanged.
- No daemon protocol changes.

## Out of scope

- Changing the Pilot's, builders', checkers' or merge agent's permissions.
- Allowing git push.
- Making the Commander/General do code work themselves. The prompt keeps them delegating.

## Acceptance criteria

- [ ] A newly started Commander session's system prompt contains no 'read-only' wording, and it says the agent can run commands and edit files but delegates code changes, builds and long-running work to tasks.
- [ ] The same holds for the General.
- [ ] The Commander can edit a tracked file in the project checkout and run a repo-changing git command (for example `git checkout -b`) without a permission prompt. `git push` is still refused. Package installs and risky commands still ask.
- [ ] The Pilot, builders, checkers and merge agent keep their current prompts, permissions and write guards. Unit tests assert the Pilot is still read-only with the source-files guard.
- [ ] A user-defined `commander` or `general` permission profile in project config still overrides the defaults.
- [ ] Role descriptions and any app or web strings no longer call the Commander or General read-only.
- [ ] Unit tests cover the new policy resolution, the write guard and the prompt selection. The touched SaturnCore suites pass under `timeout`.

## Verification

Run the SaturnCore permission, launch and prompt suites. Through the daemon, start a Commander chat and inspect the generated launch arguments and system prompt. Confirm that an Edit on a tracked file and `git checkout -b` are allowed without asking, that `git push` is refused, and that a Pilot launched in the same project is still read-only.
