---
title: "Lead runs commands itself, never edits code"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Implements the source-only write guard and the Lead prompt change in SaturnCore, with unit tests", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews the branch against the spec, especially that non-Lead agents are unchanged", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Runs the suites, launches Saturn and checks the Lead runs commands itself and asks only for source writes", skills: [qa-engineer], model: opus}
owner: ""
linked_runs: [59]
created: 2026-12-09
---

## Summary

The Lead can already run shell commands, but it still hands the user commands it could have run. Two things cause this. First, its prompt says "give the exact commands to run". Second, read-only mode treats any command that writes a file (mkdir, cp, > redirects, xcodegen, formatters) as risky and asks for an OK, which makes the model cautious. This change narrows the Lead's write guard from "any file write" to "writes to source files". A write to a git-tracked file, or a new non-ignored file in the repo, still needs the user's OK. Writes to git-ignored paths (Saturn.xcodeproj, build outputs, node_modules) and temp folders run without asking. The Lead keeps its current bans: no Edit/Write tools on the repo, no commits or merges without an OK, no `git push`, no package installs. The Lead's prompt changes to: "never give the user a command you could run; run it and let Saturn ask for the OK. Hand off only after a denial, and say what was denied." The Lead stays in the main checkout. The change applies to the Lead only. The code-reviewer, qa-tester and other read-only agents keep today's rules. All work is in SaturnCore, so one developer owns it.

## Interfaces

- ShellRisk: the read-only file-write check becomes a write guard with three modes: all files (today's read-only behaviour), source files only (new, used by the Lead), and worktree (today's builder behaviour). In source-only mode, it checks targets of mv/cp/mkdir/touch/tee/sed -i/redirects/formatters against the repo: git-tracked or new non-ignored paths need an OK (riskyCommands); git-ignored paths, temp folders and paths outside the repo follow the current rules.
- PermissionPolicy: carries the write guard. PermissionsConfig.resolve(for: .lead, readOnly: true) produces the source-only guard, and other read-only kinds keep all-files.
- ClaudeLaunch.readOnlySystemPrompt / shellRules: the Lead gets a lead-specific self-service rule ('never give the user a command you could run; run it and let Saturn ask for the OK; hand off only after a denial, saying what was denied and giving the exact command and directory') and a shell-rules sentence describing the source-only guard. Other read-only agents keep the current text.
- AgentPermissions allowed tools for the Lead: Edit/Write stay limited to temp folders; no new tool access.

## Out of scope

- Changing permissions or prompts for code-reviewer, qa-tester or other read-only agents
- Giving the Lead a scratch worktree for running commands
- Detecting or flagging Lead replies that hand shell commands to the user
- Letting the Lead commit, merge, push or install packages without an OK
- App or web UI changes (permissions.yaml schema is unchanged)

## Acceptance criteria

- [ ] With the Lead's policy, `xcodegen generate`, `swift test ...`, `xcodebuild ... build`, `npm run build` (in web/), and `mkdir`/`cp`/`>` into a git-ignored path or a temp folder produce no permission need.
- [ ] With the Lead's policy, `sed -i` on a tracked file, `echo x > AGENTS.md`, `cp a.swift Packages/.../New.swift` (new, non-ignored path), `git checkout -- file`, `git commit` and `git merge` still produce a riskyCommands need.
- [ ] The Lead still cannot use Edit/Write outside temp folders, and `git push` and package installs are still never allowed.
- [ ] A reviewer or tester (read-only, non-Lead) gets exactly the same assessments and prompt text as before. Existing tests pass unchanged.
- [ ] The Lead's system prompt contains the new hand-off rule and no longer tells it to give the user commands as a normal step. The non-Lead read-only prompt is unchanged.
- [ ] New unit tests cover the source-only guard (tracked, new non-ignored, ignored, temp and outside-repo targets) and the Lead's prompt text. `swift test --package-path Packages/SaturnCore` passes.

## Verification

Run `swift test --package-path Packages/SaturnCore` (full suite). Then build the app (`xcodegen generate && xcodebuild -scheme Saturn build`), launch Saturn, and open a Lead chat on a test repo. Ask the Lead to regenerate the Xcode project and run the web build: it should run both without handing commands over or asking for an OK. Then ask it to append a line to a tracked file with the shell: Saturn should hold that for an OK. Capture a screenshot of each outcome. Finally, check that a code-reviewer's launch arguments and prompt are unchanged by diffing them before and after the change.
