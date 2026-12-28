# Saturn eval suite

These cases measure how well Saturn's real pipeline (Commander, Pilot, builders, checkers) does on work
it has already done in this repository. The daemon loads them from `<repo>/evals` and runs them with
the `eval.suite.*` commands.

```
evals/
  cases/<id>/case.yaml        one folder per case; the folder name is the case id
  cases/<id>/*.patch          hidden tests or a planted bug, referenced from case.yaml
  rubrics/<id>.yaml           rubrics the judge scores against
  rubrics/labels/*.yaml       hand-scored samples used to measure judge agreement
```

## How a case runs

For every attempt the runner:

1. Clones this repository with `git clone --no-hardlinks` into
   `~/.saturn/evals/<runID>/<caseID>-<n>/`, removes `origin` and checks out `repoCommit` as `main`.
2. Commits the planted patch (planted-bug cases) and any model overrides.
3. Creates a hidden project (`kind: eval`) for the clone. It never shows in the sidebar, chat lists,
   the merge queue or Saturn Remote, it merges only inside the clone and it can never push.
4. Sends `request` to the project's Commander and drives the real pipeline headless: the spec and
   every approval or gate hold are approved, and each `ask_human` question is answered with the
   first `answers` entry whose `match` regex (case-insensitive) matches the question. The first
   question nothing matches stops the attempt as `unansweredQuestion`; a permission request does the
   same. Nothing waits on a person.
5. Grades the attempt, records it in the `evalRun` table and deletes the clone, the project and its
   agents. Results stay.

An attempt that runs past `timeoutMinutes` ends as `timeout`; `eval.suite.cancel` ends the rest as
`cancelled`.

## Case fields

| Field | Kinds | Meaning |
| --- | --- | --- |
| `id` | all | Lowercase letters, digits and dashes; must match the folder name. |
| `kind` | all | `replay`, `rubric` or `plantedBug`. |
| `title` | all | Shown in reports. |
| `sourceTask` | optional | The branch or task the case was taken from. |
| `repoCommit` | all | Full or short hash of a commit in this repository. |
| `request` | all | What is sent to the Commander, as a user would type it. |
| `answers` | optional | `[{match, answer}]` for questions the Commander or crew may ask. |
| `hiddenTests` | replay | Patch, relative to the case folder, applied after the run. |
| `checks` | replay | Shell commands run from the clone root after the hidden tests are applied; each must exit 0. |
| `rubric` | rubric | Id of a file in `rubrics/`. |
| `plantedPatch` | plantedBug | Patch committed before the request is sent. |
| `expectedPins` | plantedBug | `[{file, lines: [from, to]}]` the review should pin. |
| `expectedPaths` | optional, replay | Files or folders (ending in `/`) the run may change. It replaces the areas taken from the hidden tests; `spec/`, `docs/` and `evals/` are always allowed. |
| `timeoutMinutes` | all | Per attempt. |
| `baselineCostUSD` | all | Expected spend per attempt, used by `eval.suite.estimate`. |

Validation errors name the file and the field, for example
`cases/x/case.yaml: \`expectedPins[0].lines\` must be [from, to] with 1 ≤ from ≤ to`.

## Adding a replay case

Replay cases redo a merged task and check it with the tests that landed with the real change.

1. Pick a merge whose change lives in one area (`Packages/SaturnCore/`, `web/`, …). The grader fails
   an attempt that changes files outside the areas its hidden tests touch (or its `expectedPaths`), plus `spec/`, `docs/` and
   `evals/`, so the request must not ask for work in another area.
2. Set `repoCommit` to the merge's first parent: `git rev-parse <merge>^1`.
3. Write the hidden tests patch from the test files the merge added or changed:
   `git diff --full-index <merge>^1 <merge> -- <test files> > evals/cases/<id>/hidden-tests.patch`
4. Write `request` as the task brief. Name the public API the hidden tests call, or the attempt can
   only fail.
5. Add targeted checks under `timeout`:
   - SaturnCore: `timeout 1500 swift test --package-path Packages/SaturnCore --filter 'SuiteA|SuiteB'`
   - web: `cd web && npm ci --no-audit --no-fund --prefer-offline --silent && timeout 600 npx vitest run test/x.test.tsx`
6. Estimate `baselineCostUSD` from what similar tasks cost (the Spend card or `eval.suite.results`).

## Adding a rubric case

Rubric cases grade what the Commander writes, not code. The judge (default model `sonnet`,
overridable per run) scores the sample against every criterion of the rubric.

- `target: spec` grades the spec the Commander drafts. Give the case a catch-all answer
  (`match: "."`) so questions don't stop it before the spec exists.
- `target: commanderQuestions` grades the first `ask_human` question the Commander sends. Leave
  `answers` empty; if it drafts a spec without asking, the judge is told no questions were asked.

A rubric file lists `criteria: [{name, scale, guidance}]` where `scale` is `0-2` or `pass/fail`. An
attempt passes when its normalised score is at least 0.5.

## Adding a planted-bug case

Planted-bug cases check that reviewers pin real bugs.

1. Pick a merged commit as `repoCommit`.
2. Write `planted.patch`, a small realistic bug against that commit, and check it applies:
   `GIT_INDEX_FILE=/tmp/eval.index git read-tree <commit> && GIT_INDEX_FILE=/tmp/eval.index git apply --cached --check planted.patch`
3. List the buggy lines, as they read after the patch, in `expectedPins`.

Recall is the share of expected pins that some found pin overlaps (same file, overlapping lines);
precision is the share of found pins that overlap an expected one. An attempt passes at recall ≥ 0.5.

## Judge labels

Each file in `rubrics/labels/` is `{id, rubric, sample, scores: [{name, score}]}`, scored by hand.
Every run asks the judge to score the labels of the rubrics it used and reports `judgeAgreement`, the
share of criteria where the judge matched the label exactly.

## Running

Over the daemon socket (these commands are local-only; Saturn Remote can't call them):

- `eval.suite.list {repoPath?}` returns `{cases: [{id, kind, title, baselineCostUSD}]}`.
- `eval.suite.estimate {caseIDs, repeats, repoPath?}` returns `{estimatedUSD, estimatedMinutes}` and runs nothing.
- `eval.suite.run {caseIDs, repeats, models?, judgeModel?, repoPath?}` starts a run and returns `{runID}`.
  An empty `caseIDs` runs every case; `models` maps a role to a model for the clone.
- `eval.suite.cancel {runID}`, `eval.suite.runs {}` and `eval.suite.results {runID}` (live while it runs).
  Every attempt status change is broadcast as the `evalProgress` event.
- `eval.suite.export {runID, repoPath, version}` writes `docs/evals/<version>/index.html` and
  `results.json` and regenerates `docs/evals/index.html`. Nothing is committed or pushed.

Without `repoPath` the daemon uses its first project that has an `evals/` folder. Runs spend real
money, so check `eval.suite.estimate` first. The scratch clones need the network for `npm ci` and
Swift package resolution.
