---
title: Self-healing check step retries
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Engine-only change to step retry, worktree cleanup and failure classification", model: opus, model_reason: Pipeline and run lifecycle work in the engine}
  - {role: code-reviewer, name: Engine Reviewer, reason: "Checks the retry classification doesn't hide real failures", model: opus, model_reason: Subtle run-state logic}
owner: ""
linked_runs: [127]
created: 2026-12-29
brief: "When a checker or QA step fails for a Saturn problem rather than a code problem (no verdict, stale QA branch, a QA folder it can't delete), Saturn now cleans up and retries on its own. It only asks the user if it still fails after the automatic retries."
---

## Summary

Tasks 223 and 227 both failed the same way, and the user had to step in each time. First, the QA checker ended its turn twice without calling submit_verdict. The Pilot then messaged the stopped checker, which woke its old session; that session kept writing into .crew/qa-run-N while Saturn tried to delete it, giving "failed to delete '.crew/qa-run-N': Directory not empty". Later retries hit "fatal: a branch named 'crew/qa-run-N/...' already exists" from `git worktree add -b`, because the branch outlived its worktree. Once the run is marked failed, the Pilot can't retry it ("run has no hold"), so the user has to press Retry Step or ask Commander. Fix this in the engine: (1) Before a check step's worktree is recreated, stop every agent session and process tied to that worktree and wait for them to exit. Remove the folder robustly, run `git worktree prune`, and delete or reset the leftover crew/qa-run-N branch: use `worktree add -B`, or delete the branch first when it has no worktree. Relevant code: WorktreeManager.swift:76 and the check and QA worktree setup in the Pipeline and Checks folders. (2) When a checker ends without a verdict, start a fresh session on a clean worktree automatically instead of waking the old one. (3) Classify a step failure as infrastructure (no verdict or handoff, worktree or branch setup errors, folder deletion errors, the agent process crashing) or product (a real failing verdict, failing checks). Retry infrastructure failures automatically, up to 2 times per step, then raise the usual failure card to the user. Product failures keep today's flow. (4) The Pilot can retry a run that is in failed status (the run.retryStep path), so it no longer gets "no hold to resolve". (5) The Pilot prompt and tools stop the Pilot from messaging a checker whose step is being retried.

## Interfaces

## Out of scope

- UI changes beyond the existing failure card
- Retrying builder steps that fail for code reasons

## Acceptance criteria

- [ ] A check or QA step whose crew/qa-run-N branch exists without a worktree is retried successfully: the branch is reset or recreated, with no 'already exists' failure.
- [ ] Recreating a check worktree first stops any agent session or process still using it, so 'Directory not empty' no longer fails the step.
- [ ] A checker that ends its turn without a verdict gets a fresh session on a clean worktree automatically. After 2 automatic infrastructure retries of a step, the user sees the normal failure card.
- [ ] A real failing verdict or failing checks are not retried automatically; the flow is unchanged.
- [ ] The Pilot can retry a run in failed status without the 'no hold' error.
- [ ] Unit tests cover each case: stale branch, live session during cleanup, no verdict, the retry cap, and that product failures are not retried.

## Verification

Run the filtered SaturnCore suites for pipeline, worktree and check steps under timeout. Add tests with fake claude processes that reproduce stale-branch, live-session and no-verdict failures and show that the run recovers without user input.
