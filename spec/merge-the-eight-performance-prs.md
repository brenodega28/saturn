---
title: Merge the eight performance PRs
status: in-progress
version: 1
workers:
  - {role: developer, name: Integrator, reason: "Merges the eight branches in order, resolves both conflicts and fixes what breaks", model: opus, model_reason: "Engine, migration and concurrency work across large diffs"}
  - {role: code-reviewer, name: Reviewer, reason: "Reviews all eight PRs, which nobody has reviewed yet, plus the conflict resolutions and fixes, focusing on stale caches, the write guard and notifications", model: opus, model_reason: "Subtle caching, concurrency and permission risks"}
  - {role: qa-tester, name: QA, reason: "Runs the full suites, tests migration and live updates on an isolated daemon, and compares screenshots", skills: [qa-engineer], model: opus, model_reason: "End-to-end checks across the engine, app and web"}
owner: ""
linked_runs: [176]
created: 2026-12-31
brief: "Merge all eight open performance PRs (#1 to #8) into main together, resolve their two conflicts, and fix any bugs found in them."
---

## Summary

Eight performance PRs by the repo owner are open on GitHub, with no CI checks or reviews. Local main is 21 commits ahead of origin/main, so they must be integrated against local main, not GitHub's copy. One builder merges each branch in turn into a single integration branch, using real merge commits, then fixes whatever breaks. Trial merges found two textual conflicts. (1) PR 2 against main in Storage/AppDatabase+Migrations.swift: keep main's project-env-variables migration and register v51-query-indexes after it. (2) PR 3 against PR 8 in Daemon/SaturnHost+Machine.swift: runningAgents() and the session sort were both rewritten; keep PR 8's early exit and stable createdAt/id ordering along with PR 3's loadedSessions behaviour. Main also changed files under PR 2 (AppDatabaseTests), PR 3 (AgentRuntime, SaturnHost) and PR 4 (SaturnHost+Commands, AppModel) since those branches were cut, so clean text merges there still need a behaviour check. Suggested order: 6, 7, 2, 3, 8, 4, 5, 1, running the touched suites after each merge so that a failure points to one PR. It is one builder because the engine PRs meet in the same daemon files and each merge builds on the last. Once this merges into local main, the Commander pushes main with the user's OK, and GitHub then marks the PRs as merged because their head commits are in main's history.

## Interfaces

- No new commands, endpoints or settings: daemon protocol JSON and web/src/protocol.ts stay compatible
- New GRDB migration v51-query-indexes (PR 2): additive indexes only, registered after project-env-variables; no shipped migration changes
- Integration branch: one `git merge --no-ff origin/10wh/<branch>` per PR. No squash, rebase or cherry-pick; fixes go in separate commits that name the PR they fix

## Out of scope

- New optimisations beyond what the PRs contain
- Reproducing every benchmark number claimed in the PR descriptions
- Pushing to GitHub, and closing PRs or deleting their branches: the push happens after the merge, with the user's OK
- Rewriting or force-pushing the PR branches

## Acceptance criteria

- [ ] The head commit of each of the eight origin/10wh/* branches is an ancestor of the integration branch (`git merge-base --is-ancestor`)
- [ ] No conflict markers remain, and everything on local main before this work is still present, including project environment variables, app instances with app.restart, and the Run card
- [ ] v51-query-indexes runs after project-env-variables, and both a fresh database and one already migrated to current main migrate without losing data
- [ ] With PR 3's idle caching, live state still updates promptly for app instances, background jobs, agent CLIs, the merge queue, project changes and agent status; anything stale is fixed and has a regression test
- [ ] PR 7's config cache picks up edits to .saturn files, and its async write guard still blocks or asks for every command and path that main does, including pushes, sudo and git-ignored paths
- [ ] PR 6's JSON parser and serializer match the previous results on its parity tests
- [ ] PR 8's notifications and task reports are neither dropped nor duplicated, and pausing or stopping still reaches every running or queued agent
- [ ] The full SaturnCore suite, SaturnUI tests, SaturnTests where they can run without launching the app, web tests and web build, and the unsigned app build all pass; any failure that also occurs on main is named with proof
- [ ] Timing assertions added by the PRs are not flaky: any that fail under load are loosened or replaced with count-based checks
- [ ] The final report lists, per PR, the conflicts resolved, the defects found and the fixes made

## Verification

On the integrated tree, run the full SaturnCore suite (`timeout 1500 swift test --package-path Packages/SaturnCore`), the SaturnUI tests, and in web/ `npm test`, `npm run build` and `npm run screenshots`. Do the unsigned app build from AGENTS.md. Use an isolated copy of the built saturnd, never the user's daemon or data, to migrate a database created by main, then start an agent, an app instance and a task and watch live updates arrive after an idle period. Use scripts/render-view for the diff, code and Markdown views in light and dark, and compare them with main.
