---
title: Commander and General get full Claude Code permissions
status: in-progress
version: 1
workers:
  - {role: developer, name: Permissions Dev, reason: "Changes the permission profiles, push denial, write guard, launch rules and role prompts in SaturnCore", model: opus, model_reason: Engine and security-sensitive permission logic}
  - {role: code-reviewer, name: Reviewer, reason: Checks that only commander and general are loosened and every other agent stays blocked from pushing, model: opus, model_reason: Permission changes need a careful review}
  - {role: qa-tester, name: QA, reason: Runs the targeted SaturnCore suites end to end, model: sonnet, model_reason: Targeted suite run}
owner: ""
linked_runs: [140]
created: 2026-12-12
brief: "The Commander and the General are no longer blocked from anything. They start with write access in the project checkout, can run git push after the user's OK, and get the same permission prompts as a plain Claude Code session. Pilots, builders, checkers and the merge agent keep their current rules."
---

## Summary

The user wants the Commander and the General to have the same permissions as a normal Claude Code instance. Today Saturn blocks them in several ways. (1) Every agent's `git push` is denied by a hard rule: `PermissionRequests.gitPushDenial` returns `neverPushReason`, and `policyBlocksPush` applies too. The launch prompt adds `ClaudeLaunch.neverPushRule` ("git push is never allowed: Saturn blocks it"), and `PermissionsConfig.commanderLevels` sets `.gitPush: .never`. (2) The Commander launches read-only (`launchesReadOnly`, `WriteGuard.for` gives `.sourceFiles(repo:)`), its prompt says "You start read-only and never edit, create or delete files here or commit", and it must call open_worktree to change code. (3) Its role prompt says it never edits code itself. Change all of this for `AgentKind.commander` and `.general` only. They launch with write access in the project's own checkout, with no write guard limiting them to a worktree. No capability is `.never` for them. editFiles, runShell and network are allow. gitPush, installPackages and riskyCommands are ask, which goes through the existing Saturn permission card, so the user OKs it once like Claude Code's prompt and "allow similar" works. The hard git push denial, the never-push prompt rule and the "you never edit / read-only" wording must not apply to them. Rewrite their prompts to say they may edit, commit and push with the user's OK, and that they should still hand larger code work to tasks as a recommendation, not a block. open_worktree stays available but optional. Pilots, builders, checkers and the merge agent keep the never-push and worktree rules. A user's own permissions.yaml profile for commander/general is still respected. Only the built-in defaults change, plus a one-time migration that changes a commander or general profile's stored `git_push: never` to `ask`, if that is a built-in value that was saved and not a user choice. If they can't be told apart, leave user files alone and note it in the report.

## Interfaces

- `PermissionsConfig.commanderLevels` and `generalProfile`: editFiles/runShell/network = allow; gitPush/installPackages/riskyCommands = ask
- `PermissionRequests.gitPushDenial` / `policyBlocksPush` skip agents whose kind is .commander or .general; the push goes to the normal ask flow
- `ClaudeLaunch.shellRules` leaves out `neverPushRule` for commander/general and says pushes ask for the user's OK
- `WriteGuard.for` / `launchesReadOnly`: commander and general are never read-only and get no write guard tied to a worktree
- Role prompts in Config/RoleDefinition.swift (commander, general and their shared preamble): no 'read-only / never edit / never commit' wording; delegating to tasks is a recommendation

## Out of scope

- Permissions of Pilots, builders, checkers and the merge agent
- Settings UI changes beyond what the existing permission profile editor already shows
- Bypassing the user's own permissions.yaml choices

## Acceptance criteria

- [ ] A Commander or General running `git push` gets a Saturn permission card instead of a hard deny. After the user allows it, the push runs
- [ ] A Pilot, builder, checker or merge agent running `git push` is still denied with neverPushReason
- [ ] A Commander can Edit/Write files in the project's main checkout without calling open_worktree and without a write-guard prompt for source files
- [ ] The Commander's and General's launch prompts contain no 'never allowed', 'Saturn blocks it', 'read-only' or 'never edit' text; Pilot/builder prompts still contain the never-push rule
- [ ] No PermissionCapability resolves to .never for commander or general under the built-in config
- [ ] Unit tests cover push handling for each agent kind, the launch read-only flag, the write guard and the prompt text. The PermissionProfiles, PermissionRequests, ClaudeLaunch and Roles suites pass under timeout

## Verification

Run the filtered SaturnCore suites (permissions, launch, roles, permission requests) under timeout. Add tests that feed a `git push origin main` Bash hook input for a commander agent (expect an ask) and for a builder (expect a deny), and that build the commander launch arguments and check they are not read-only.
