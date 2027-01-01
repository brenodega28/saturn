---
title: New testing rules for every agent
status: in-progress
version: 1
workers:
  - {role: developer, name: Prompt Dev, reason: Writes the shared rules and replaces the old wording, model: sonnet, model_reason: Well-scoped text changes}
  - {role: code-reviewer, name: Code Reviewer, reason: Checks the prompts agree with each other, model: opus, model_reason: Prompt contradictions are subtle and affect every project}
owner: ""
linked_runs: [207]
created: 2027-01-01
brief: "Agents test each behaviour once, at the cheapest level, and extend existing tests before adding new ones. Reviewers flag redundant tests."
---

Part of the roadmap “Fast, small test suites”.

## Summary

Point 3. Writes one shared rules text and uses it in the builder, reviewer, QA and merge agent prompts, the testing expectations, project templates and the repo rating. Updates this repo's AGENTS.md files and agent profiles to match. Owns those prompt and document files and leaves the Checks folder alone.

## Interfaces

- TestingRules.builder, TestingRules.reviewer and TestingRules.qa: static String texts in SaturnCore, used by every prompt that mentions tests

## Out of scope

## Acceptance criteria

- [ ] The builder rules say: test each behaviour once at the cheapest level; extend or parameterize an existing test before adding one; skip trivial code; no real sleeps; real processes and network only in end-to-end tests; run only affected tests while building
- [ ] Reviewer prompts ask for pins on redundant, trivial or slow tests, and no longer treat every test edit as a defect, only ones that lose coverage
- [ ] QA prompts say to use the check results already recorded and run only what they don't cover
- [ ] The testing expectation for unit tests asks for the behaviour to be covered, not for a new test per change
- [ ] Templates and the rate-repo skill follow the same rules, and rate-repo scores speed as well as presence of tests
- [ ] This repo's AGENTS.md files, qa-engineer skill and .saturn/agents profiles carry the rules without contradicting them
- [ ] No prompt still tells an agent to add tests for every change

## Verification

Search the prompts, templates and docs for old wording, and run the prompt and template suites under timeout.
