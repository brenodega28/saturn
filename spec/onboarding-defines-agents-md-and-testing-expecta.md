---
title: Onboarding defines AGENTS.md and testing expectations
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: builder, name: Onboarding Testing Builder, reason: "One task: the onboarding text, propose_setup fields, AGENTS.md merge, testing.yaml and its enforcement. The card, apply and enforcement all depend on the same TestingExpectations type, so they can't be tested apart.", model: opus}
  - {role: checker, name: QA, reason: "Runs the engine tests and walks through onboarding on a web repo and an API repo, the yolo run and the version bump, with fresh eyes.", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [43]
created: 2026-12-01
---

## Summary

Onboarding gets two new steps between the mission and the agents. In the first, the Lead confirms the stack and the repo's purpose with the user. In the second, it agrees with the user on what testing each change needs: unit, integration, e2e, screenshots, using the app, or yolo (nothing required). The Lead proposes defaults that fit the stack: web gets unit, e2e and screenshots; an API or backend gets unit and integration; a mobile or desktop app gets screenshots, e2e and using the app; a CLI or library gets unit. propose_setup gains an agents_md field with the Stack, Purpose and Testing sections and a testing field. On Apply, Saturn merges those sections into AGENTS.md and keeps everything else in the file. It also makes sure CLAUDE.md points to AGENTS.md and writes a structured .saturn/testing.yaml. Saturn then enforces testing.yaml. Builders and QA checkers get the expectations in their prompts, a QA step is skipped as passed under yolo, and the screenshot gate only runs when screenshots are expected. The bundled onboarding moves to version 2 with force_onboarding: true, so existing projects run it again.

## Interfaces

- Resources/Onboarding/onboarding.yaml: version 2, force_onboarding: true. The instructions add (a) a Stack & purpose step that confirms the languages, frameworks and kind of app (web, API, mobile/desktop, CLI/library) and what the repo is for, and (b) a Testing step that offers stack-based defaults (web: unit, e2e, screenshots; API: unit, integration; app: screenshots, e2e, use_app; CLI/library: unit) plus yolo, using ask_human with options. The propose_setup step names the new fields.
- TestingExpectations (SaturnCore, .saturn/testing.yaml): { expectations: [unit|integration|e2e|screenshots|use_app], notes: String? }. An empty list means yolo. load(repository:) returns nil when the file is missing. It has a promptBlock: String that describes the expectations in plain words, and isYolo.
- ProjectConfig gains testing: TestingExpectations?, loaded by ProjectConfigLoader. An unknown expectation value is a ConfigIssue.
- propose_setup / SetupProposal gain agents_md: { stack: String, purpose: String, testing: String } (all required) and testing: TestingExpectations (required). Validation reports empty sections and unknown expectation values.
- AgentInstructions.mergeSections(_ sections: [(heading, body)], repository:) -> String. It replaces the body of an existing `## Stack`, `## Purpose` or `## Testing` section in place, or appends any that are missing. All other content is kept exactly. If AGENTS.md doesn't exist, it starts from the current template (or imports CLAUDE.md as setUp does), and the CLAUDE.md pointer is ensured.
- SetupProposal.files(in:) adds AGENTS.md (with the merged content, marked overwrite when the file exists), CLAUDE.md when the pointer has to be added, and .saturn/testing.yaml. The card lists them like the other files.
- Run prompts: builder (spawn) and checker agents in a run get TestingExpectations.promptBlock when testing.yaml exists. The QA integration-worktree agent step is told to verify exactly those expectations.
- QA under yolo: an agent step that runs in the QA integration worktree is skipped. It records a step note ('Skipped: testing is yolo') and takes its passed/approved route.
- Screenshot gate (AgentWorkflowDriver+Gates): it emits 'UI change without a screenshot' only when testing.yaml lists screenshots, or when there is no testing.yaml (today's behaviour).

## Out of scope

- Saturn writing or running test suites itself, or adding new check commands from the testing choice
- New gate kinds for e2e or unit coverage. Enforcement means prompts, the QA skip and the screenshot gate only
- Changing the default bundled workflows' shapes (feature-delivery has no QA step; only workflows that have one are affected)
- Generating skills for agent profiles
- Onboarding remote (SSH) projects
- Committing the files Apply writes

## Acceptance criteria

- [ ] In a web repo (for example a React app), the Lead's onboarding states the detected stack and purpose for the user to confirm, then proposes unit, e2e and screenshots as the default testing. For an API-only repo it proposes unit and integration, and for a SwiftUI or mobile app it proposes screenshots, e2e and use_app. Yolo is always offered.
- [ ] propose_setup without agents_md or testing, with an empty section, or with an unknown expectation value returns errors to the Lead and posts no card.
- [ ] The setup card lists AGENTS.md (marked overwrite when it exists) and .saturn/testing.yaml, and the AGENTS.md preview shows the merged result.
- [ ] Apply on a repo with an existing AGENTS.md keeps every line outside the Stack, Purpose and Testing sections byte-for-byte. Those three sections are replaced if present and appended if missing.
- [ ] Apply on a repo with no AGENTS.md creates one with the three sections and makes CLAUDE.md point to @AGENTS.md. Existing CLAUDE.md content is kept, the same way setUp does today.
- [ ] .saturn/testing.yaml is written with the agreed expectations and loads into ProjectConfig. A malformed file shows a ConfigIssue and doesn't crash.
- [ ] In a run, builder and checker prompts include the testing expectations block when testing.yaml exists, and nothing extra when it doesn't.
- [ ] With testing.yaml set to yolo, a workflow's QA step (an agent step in the integration worktree) is skipped as passed with a visible note, and the run continues to approval.
- [ ] The UI-change-without-screenshot finding appears when screenshots is expected or there's no testing.yaml, and doesn't appear when testing.yaml exists without screenshots (including yolo).
- [ ] The bundled onboarding is version 2 with force_onboarding: true. Opening a project recorded at version 1 reopens onboarding, and Apply records version 2.
- [ ] Engine tests cover TestingExpectations load and validation, mergeSections (existing file, missing file, partial sections), the new propose_setup validation, the files Apply writes, the yolo QA skip, the screenshot gate rule and the version bump. `swift test --package-path Packages/SaturnCore` passes, and the Saturn scheme builds.

## Verification

Run `swift test --package-path Packages/SaturnCore` and build the Saturn scheme. In the app: (1) Open a sample React repo that has an existing AGENTS.md with custom lines and run /onboarding. Check that the Lead confirms the stack and purpose, proposes unit, e2e and screenshots, and that after Apply the custom lines are intact, the three sections exist and .saturn/testing.yaml matches. (2) Repeat on an API-only repo and check that it defaults to unit and integration. (3) Choose yolo, run a workflow that has a QA step, and check that QA is skipped with a note and a UI change raises no screenshot warning. (4) Open a project whose onboarding.yaml records version 1 and check that onboarding reopens.
