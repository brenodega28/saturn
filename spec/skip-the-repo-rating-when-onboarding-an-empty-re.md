---
title: Skip the repo rating when onboarding an empty repo
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Changes the setup note and onboarding step, and adds tests", model: sonnet, model_reason: "Small, well-scoped change in about four files"}
  - {role: code-reviewer, name: Reviewer, reason: Checks both repo cases and that the scan happens before files are written, model: sonnet, model_reason: Small diff}
owner: ""
linked_runs: [180]
created: 2026-12-31
brief: Onboarding no longer runs /rate-repo when the repo has no source code yet; it ends once the setup is applied.
---

## Summary

Onboarding always ends by rating the repo, which is pointless when there is no code. Two places ask for it: step 8 of Packages/SaturnCore/Sources/SaturnCore/Resources/Onboarding/onboarding.yaml, and ChatSession.setupAppliedNote (Pipeline/ChatSession.swift, sent from applySetup, which also calls driver.ratingStarted). Reuse the existing definition of empty, ProjectScan.isEffectivelyEmpty (Config/ProjectSetup.swift, ProjectScan.scanFiles). Trap: applying the setup writes AGENTS.md, the mission and other files that make the repo look non-empty, so take the scan in applySetup BEFORE proposal.apply writes anything. When the repo was empty, don't call ratingStarted, and send a note telling the agent to confirm briefly what changed, not to rate the repo, and that onboarding is finished; it can mention that the user can type /rate-repo once there is code. Otherwise behave as today. Update step 8 of onboarding.yaml to match, so the instructions and the note never disagree. Do NOT bump `version` in onboarding.yaml: with force_onboarding on, a bump makes every existing project onboard again.

## Interfaces

## Out of scope

- Changing what counts as an empty repo
- Blocking /rate-repo when the user runs it themselves
- Rating the repo automatically later, once it has code
- App and web UI changes

## Acceptance criteria

- [ ] Applying the setup in an effectively empty repo sends a note that does not ask for a rating and says onboarding is finished, and no rating timer is started
- [ ] Emptiness is judged before the setup files are written, proven by a test that applies a real proposal to an empty repo
- [ ] Applying the setup in a repo with source code still asks for the rating and starts its timer, as today
- [ ] Step 8 of onboarding.yaml says to skip the rating when the repo is effectively empty
- [ ] The version in onboarding.yaml is still 2
- [ ] Typing /rate-repo and the re-rate button work as before in any repo
- [ ] The Onboarding, SetupProposal, RepoRating and ProjectSetup test suites pass

## Verification

Run `timeout 900 swift test --package-path Packages/SaturnCore --filter 'Onboarding|SetupProposal|RepoRating|ProjectSetup'`. Tests should drive applySetup end to end with a fake agent, once in an empty repo and once in a repo with source code, and check the note the agent receives.
