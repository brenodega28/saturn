---
title: Eval page and eval suite
status: in-progress
version: 1
workers:
  - {role: developer, name: Metrics Engine Dev, reason: "Owns run outcome and config tagging (migration run-eval-tags, hooks where runs start, merge, close and fail), eval.metrics, and EvalReportRenderer (Core/Quality/Eval*, Core/Rendering/EvalReport*), with tests", model: opus, model_reason: Migration and pipeline hooks in the engine}
  - {role: developer, name: Suite Engine Dev, reason: "Owns Core/Evals/* (case and rubric formats, EvalSuiteRunner, graders, judge, planted bugs, the evalRun migration, eval.suite.* commands and export) and the evals/ folder with the initial cases built from this repo's history; uses the frozen renderer signature", model: opus, model_reason: Headless pipeline runner and protocol work}
  - {role: developer, name: macOS Dev, reason: "Owns the Debug-only Eval page in Saturn/: Metrics and Suite tabs, merging metrics across workspaces, filters, the estimate sheet, progress, results, both exports and render-view fixtures; builds against the frozen commands", model: sonnet, model_reason: UI work against a frozen contract}
  - {role: code-reviewer, name: Code Reviewer, reason: "Reviews the three branches, especially scratch-run isolation (no pushes, no merge-queue or sidebar leakage) and that the page is compiled out of Release", model: opus, model_reason: Isolation and protocol review across engine and app}
  - {role: qa-tester, name: QA Tester, reason: "Runs the touched suites, Debug and Release builds, one real replay case and one planted-bug case, and checks the exported HTML and screenshots", skills: [qa-engineer], model: sonnet, model_reason: Running suites and checks}
owner: ""
linked_runs: [105]
created: 2026-12-28
brief: "A Debug-only Eval page shows how well Saturn's tasks turn out across every machine and project, tagged by model and prompt version, and exports it as HTML. The same page runs a real-model eval suite (replayed tasks, rubric-graded specs, planted-bug reviews) and exports it to docs/evals/<version>/ for GitHub Pages."
---

## Summary

Saturn has no way to tell whether a prompt, model or crew-sizing change made it better. This adds two layers. (1) Production metrics. Every run gets an outcome label (merged first try, merged after rework, closed, failed) and a config tag (model per role, a hash of the role and prompt definitions, the Saturn version). A new `eval.metrics` command turns those, plus the existing QualityWeek data, into rates per project and per config. (2) An eval suite. `evals/` in this repo holds cases built from real tasks merged here, pinned to their commits. Replay cases run the real pipeline headless in a scratch clone, with gates auto-approved and `ask_human` answered from a script, then grade the result with hidden acceptance tests and deterministic checks. Rubric cases have a judge model score the specs and Commander questions the pipeline produced. Planted-bug cases inject a known bug into a merged branch and measure whether the checkers pin it (recall) and how many pins are false (precision). The Eval page exists only in Debug builds (`#if DEBUG`, so only when run from Xcode). It has a Metrics tab: all projects on every connected machine, filterable by project and date range, with Export HTML. It also has a Suite tab: pick cases and repeats, see a cost estimate, confirm, watch progress, view results and compare with the previous run, and Export to `docs/evals/<version>/` with a versions index. Committing and pushing that folder publishes it through GitHub Pages from `docs/`. Suite runs never touch real projects, never push, and are kept out of the metrics.

## Interfaces

- Migration `run-eval-tags`: columns `run.outcome TEXT NULL` (`mergedFirstTry` | `mergedAfterRework` | `closed` | `failed`), set when the run merges, its task closes, or it fails for good, and `run.configTag TEXT NULL` (JSON `{ saturnVersion, promptHash, models: { <role>: <model> } }`), set at run start. `promptHash` is a SHA-256 over the role definitions and agent guides used. Backfill: existing runs get outcomes derived from their recorded state, and `configTag` stays null (shown as `untagged`)
- Daemon `eval.metrics { projectID?: Int, since: ISODate, until: ISODate }` → `EvalMetrics { machine: { daemonID, name }, projects: [ { projectID, name, runs, outcomes: { mergedFirstTry, mergedAfterRework, closed, failed }, firstTryRate, reworkRate, checkFailFirstRate, sentBackRate, costUSD, costPerApprovedUSD, medianMinutesToMerge, userInterventions } ], byConfig: [ { configTag, runs, firstTryRate, reworkRate, costPerApprovedUSD, medianMinutesToMerge } ], weeks: [ QualityWeek-derived rows ] }`. Runs from eval scratch projects are excluded
- Core: `EvalReportRenderer.metricsHTML(_ reports: [EvalMetrics], filter: EvalFilter) -> String` and `EvalReportRenderer.suiteHTML(_ run: EvalSuiteRun, previous: EvalSuiteRun?) -> String`: self-contained HTML (inline CSS and SVG charts, no external requests), light and dark via `prefers-color-scheme`
- Case files `evals/cases/<id>/case.yaml`: `{ id, kind: replay | rubric | plantedBug, title, sourceTask?, repoCommit, request, answers: [ { match: regex, answer } ], hiddenTests?: path to a patch adding tests, checks: [shell commands], rubric?: rubric id, plantedPatch?: path, expectedPins?: [ { file, lines: [from, to] } ], timeoutMinutes, baselineCostUSD }`. `evals/rubrics/<id>.yaml`: `{ id, target: spec | commanderQuestions, criteria: [ { name, scale: 0-2 | pass/fail, guidance } ] }`. `evals/rubrics/labels/*.yaml` holds human-labelled examples used to report judge agreement. `evals/README.md` explains how to add a case
- Initial cases, built from tasks merged in this repo: at least 8 replay, 4 rubric (spec quality and Commander questions) and 8 planted-bug, each pinned to a real commit
- Runner: `EvalSuiteRunner` clones the repo at `repoCommit` into `~/.saturn/evals/<runID>/<caseID>-<n>/` as a hidden project (`project.kind = eval`, not in the sidebar, chats, merge queue or metrics). It runs the real pipeline with auto-approved gates, scripted `ask_human` (an unmatched question fails the case with `unansweredQuestion`), no push and no merge outside the scratch clone, and a per-case timeout. Graders: hidden tests plus checks (pass/fail), diff within expected paths, rubric score from a judge model (default `sonnet`, overridable), and pin recall and precision against `expectedPins` (a pin overlapping the expected lines counts as a hit)
- Daemon `eval.suite.list` → `{ cases: [ { id, kind, title, baselineCostUSD } ] }`. `eval.suite.estimate { caseIDs, repeats }` → `{ estimatedUSD, estimatedMinutes }` (baseline cost × repeats, plus judge cost). `eval.suite.run { caseIDs, repeats, models?: { <role>: <model> }, judgeModel? }` → `{ runID }`. Event `evalProgress { runID, caseID, attempt, status, costUSD }`. `eval.suite.cancel { runID }`. `eval.suite.runs` → the history. `eval.suite.results { runID }` → `EvalSuiteRun { runID, startedAt, endedAt, configTag, cases: [ { caseID, kind, attempts: [ { passed, score?, recall?, precision?, costUSD, minutes, failure? } ] } ], totals: { passRate, meanRubricScore, pinRecall, pinPrecision, costUSD, judgeAgreement } }`, stored in a new `evalRun` table (migration `eval-runs`)
- Daemon `eval.suite.export { runID, repoPath, version }` writes `<repoPath>/docs/evals/<version>/index.html` and `results.json`, and regenerates `<repoPath>/docs/evals/index.html`, which lists every version folder with its headline numbers. It doesn't commit or push
- macOS (all inside `#if DEBUG`): an `Eval` entry in the sidebar's tools area opens an `EvalPage` tab with Metrics and Suite tabs. Metrics merges `eval.metrics` from every connected workspace, filters by project and date range, shows rates per project and per config with a trend chart, and offers `Export HTML…` (save panel, uses `metricsHTML`). Suite has a case picker with repeats, an estimate sheet that needs confirmation before it runs, live progress with cancel, results with a comparison to the previous run, and `Export to docs/evals…` (version defaults to the app's `CFBundleShortVersionString`, repo path to the Saturn project). Release builds contain none of it

## Out of scope

- The Eval page in Release builds or the web client
- Committing, pushing or deploying the docs folder (the user commits and pushes; Pages serves `docs/`)
- A GitHub Action or CI running the suite
- Hard spending caps (an estimate plus confirmation only)
- Evals for projects other than Saturn itself
- Changing prompts or models based on results

## Acceptance criteria

- [ ] New runs get a configTag at start and an outcome when they merge, close or fail. Existing runs are backfilled with outcomes and show as `untagged`
- [ ] In a Debug build the Eval entry and page exist. A Release build (`-configuration Release`) contains no Eval symbols or UI (checked with `nm`/strings on the built binary)
- [ ] The Metrics tab shows every connected machine's projects. Filtering to one project and a date range updates every number and the chart, and per-config rows let two config tags be compared
- [ ] Export HTML writes one self-contained file that opens offline and shows the same numbers as the page in light and dark
- [ ] `evals/` holds at least 8 replay, 4 rubric and 8 planted-bug cases from real Saturn tasks, each pinned to an existing commit, plus a README
- [ ] Running a suite first shows the estimate and runs nothing until confirmed. Progress updates per case and cancel stops it
- [ ] A replay case runs the real pipeline in a scratch clone, grades it with its hidden tests, and leaves no trace in the sidebar, the merge queue, git remotes or the metrics
- [ ] A question the case script can't answer fails that case with `unansweredQuestion` instead of hanging
- [ ] Rubric cases report a judge score per criterion, and the results show judge agreement against the labelled examples
- [ ] Planted-bug cases report pin recall and precision, and a pin overlapping the expected lines counts as a hit
- [ ] Export to docs/evals writes `docs/evals/<version>/index.html` and `results.json` and an updated `docs/evals/index.html` listing every version, without committing
- [ ] The SaturnCore and SaturnUI suites stay green, and the suite runner has unit tests using the fake `claude`

## Verification

SaturnCore unit tests cover outcome and config tagging plus the backfill, `eval.metrics` aggregation and its exclusion of eval projects, the HTML renderers (snapshot-style checks for the numbers present, no external URLs), case and rubric parsing and validation, and the runner end to end with the fake `claude`: a passing case, a failing hidden test, an unanswered question, a timeout, a planted-bug recall and precision calculation, cancel, and export writing the docs tree in a temp repo. Validate the real cases with `eval.suite.list` and a dry check that every `repoCommit` exists. macOS: the unsigned Debug agent build shows the page; a Release unsigned build proves it's compiled out. `scripts/render-view` light and dark of the Metrics tab, the Suite tab, the estimate sheet and results, with fixtures. QA runs one real replay case and one planted-bug case with real models (after showing the estimate) to prove the pipeline works for real, and opens both exported HTML files.
