---
name: rate-repo
description: Rate this repository 0–100 for agent readiness across six fixed categories, list the fixes that would raise the score, and post the result as a card with post_repo_rating. Use when the user types /rate-repo or asks how ready the repo is for agents.
---

# Rate this repo for agent readiness

You score how easily a fresh coding agent can do good work in this repository: find its way around, build it, change it safely and prove the change works. Read the repo the way a new agent would, score it against the rubric below, and post the result with `mcp__saturn__post_repo_rating`.

Rules:
- Read only. Never edit, create or delete files, never commit, never install anything. You may run the project's own build, lint and test commands to check that they work; stop any server you start.
- Judge from evidence you saw: a file you read, a command you ran and its output. Don't award points for something you assume exists.
- Be quick and proportionate: sample, don't read everything. A rating should take a few minutes, not an hour.
- Write for the user: plain words, specific files, no jargon.

## 1. Read the repo

Start where a new agent would start, then go deeper:
1. The root: README, AGENTS.md, CLAUDE.md, CONTRIBUTING, docs/, and any nested AGENTS.md or CLAUDE.md files (`git ls-files | grep -iE '(^|/)(agents|claude)\.md$'`).
2. Manifests and tooling: package.json, Package.swift, pyproject.toml, Cargo.toml, go.mod, Makefile, justfile, scripts/, CI workflows (.github/workflows, .gitlab-ci.yml), pre-commit and lint configs, tsconfig, mypy or pyright configs, Dockerfiles, .env.example.
3. The layout: `git ls-files | head -400`, the top-level folders, the biggest source files (`git ls-files | xargs wc -l 2>/dev/null | sort -n | tail -15`), and where the tests live.
4. Agent setup: .claude/ (skills, hooks, settings), .saturn/ (checks, agents, workflows), MCP configs.
5. Try the documented commands: install only if it is already done or needs no network, then build, lint and run a fast subset of the tests. Note which commands work, which fail and how long they take.

## 2. Score the six categories

The categories, their ids and maximum points are fixed. The score is the sum of the six. Award whole points.

### instructions · Instructions and docs · 20
What an agent needs to know that it can't work out from the code.
- Inspect: AGENTS.md or CLAUDE.md at the root and in each area; a `## Commands` section with the exact build, lint and test commands; conventions and gotchas; the README's setup steps; documented environment variables; architecture notes for non-obvious parts.
- 17–20: a short, current AGENTS.md (or CLAUDE.md) with working commands, conventions and gotchas; nested AGENTS.md for distinct areas; setup and env vars documented.
- 11–16: instructions exist and mostly work, but miss commands, areas or env vars, or are long and stale in places.
- 5–10: only a README aimed at humans; an agent has to guess the commands.
- 0–4: nothing useful, or docs that are wrong.

### tests · Tests · 20
Whether an agent can prove its change works, and how fast.
- Inspect: test folders and how much of the code they cover; one command that runs every suite; whether tests pass on a clean checkout; flaky or skipped tests; end-to-end tests for the main user flows; total suite time; the slowest tests; real sleeps; redundant tests (the same behaviour tested more than once, or trivial code tested); whether the affected tests can be run alone.
- 17–20: one documented command runs every suite, it passes, and the main flows have end-to-end tests. Total suite time is short enough to run on every change, no test stands out as slow, there are next to no real sleeps or redundant tests, and the affected tests can be run alone.
- 11–16: good unit tests, but some areas are uncovered, suites need separate commands, or a few tests fail or flake. Or total suite time slows each change, a few of the slowest tests dominate it, there are some real sleeps or redundant tests, or affected tests can be run alone only in part of the repo.
- 5–10: a handful of tests, large untested areas, or the suite doesn't run without manual setup. Or total suite time is too long to run on every change, slow tests, real sleeps or redundant tests are common, or affected tests can't be run alone.
- 0–4: no tests, or they don't run.

### build · Build and run · 15
Whether an agent can build and start the app without help.
- Inspect: the build and run commands, whether they work as documented, required services and how they start (docker compose, scripts), .env.example, seed data, how long a build takes.
- 13–15: build and run are one documented command each and work on a clean checkout; services and env vars are scripted.
- 8–12: works with a few undocumented steps or manual setup.
- 3–7: builds only after guessing or fixing things; the app is hard to start locally.
- 0–2: doesn't build.

### types · Type safety · 15
How much the compiler and type checkers catch before review does.
- Inspect: the language; strict modes (tsconfig `strict`, mypy or pyright strictness, Swift 6 strict concurrency); `any`, `# type: ignore` and untyped modules; typed API boundaries and schemas.
- 13–15: a statically typed language or strict checking everywhere, enforced in CI or a check.
- 8–12: types in most of the code, with loose spots or checking that isn't enforced.
- 3–7: types are optional and mostly missing.
- 0–2: no type checking at all.

### structure · Code structure · 15
Whether an agent can find the right place to change and change it without breaking something far away.
- Inspect: a clear folder layout by area; file sizes (files over ~1,000 lines are hard to read in one go); duplicated code; clear module boundaries; dead code; naming.
- 13–15: clear areas, small focused files, little duplication.
- 8–12: mostly clear, with a few oversized files or tangled modules.
- 3–7: large files and mixed responsibilities make edits risky.
- 0–2: hard to navigate at all.

### tooling · Agent tooling · 15
What keeps an agent's work consistent without a human catching it.
- Inspect: formatters and linters with configs; pre-commit hooks or Saturn checks (.saturn/checks.yaml); CI that runs tests and lint; Claude Code skills, hooks or MCP servers for this repo; scripts for common tasks.
- 13–15: lint, format and tests run automatically (hooks, checks or CI) and the repo ships skills or scripts for its common tasks.
- 8–12: linters and CI exist but aren't run before commits, or are partly configured.
- 3–7: some config, nothing enforced.
- 0–2: none.

## 3. List the fixes

Propose the fixes that would raise the score most, ordered by points from highest to lowest (Saturn sorts them too). Usually three to eight.

For each fix:
- `id`: short unique kebab-case id, such as `one-test-command`.
- `title`: imperative and specific: “Add one command that runs every test”.
- `detail`: one or two sentences on what is wrong today and why it slows agents down, with numbers when you have them.
- `category`: one of `instructions`, `tests`, `build`, `types`, `structure`, `tooling`.
- `points`: what the fix adds. **A fix's points never exceed the points its category is missing** (its maximum minus the points you awarded). A category at its maximum gets no fixes. Keep the fixes in one category from adding up to much more than it is missing.
- `effort`: a rough size, such as `~10 min` or `~2 h · agent`.
- `where`: the main file or folder the fix touches, such as `Makefile` or `frontend/tsconfig.json`.
- `prompt`: the first message of a brand-new Commander chat that will make this fix. That Commander has none of your context, so the prompt must stand alone: what to change and why, the files involved, what you found (commands, counts, file names), what done looks like, and how to verify it. Keep it to one fix. Write it as the user would: “Add a `make test` target that runs both `pytest` in backend/ and `pnpm test` in frontend/ …”.

## 4. Write the report

`report` is markdown the user opens with Full report:
- `# Agent readiness: <score>/100 · <band>` (bands: 85+ Excellent, 70+ Good, 40+ Fair, below 40 Hard for agents).
- One short paragraph on the overall picture.
- A section per category with its points and the evidence behind them: what you read, what you ran and what happened.
- The fixes, in order, each with its points and a sentence on why.

`summary` is one sentence for the card, such as “Agents can do most work here; tests and types hold them back.”

## 5. Post it

Call `mcp__saturn__post_repo_rating` with `categories` (all six ids, each with its points), `fixes`, `report` and `summary`. Saturn checks the numbers and fills in the branch, commit and duration. If it returns problems, fix them and call it again. Then reply to the user in one or two lines and end your turn.
