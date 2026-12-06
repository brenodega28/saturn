---
title: One developer agent and /rate-repo
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: core-builder, name: Swift Builder, reason: "Owns Packages/SaturnCore, Saturn/, Packages/SaturnUI, .saturn/ and all AGENTS.md files: skill, tool, storage, commands, onboarding, the app card and the self-migration (the engine and app compile together, so one owner)", model: opus}
  - {role: web-builder, name: Web Builder, reason: "Owns web/ including protocol.ts: the repo-rating card, report drawer and actions, built against the JSON contract with fixtures", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews both branches against this spec and pins findings, model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Builds and runs the app and web client, runs /rate-repo and onboarding end to end, and takes the screenshots", skills: [qa-engineer], model: opus}
owner: ""
linked_runs: [56]
created: 2026-12-05
---

## Summary

This change does two things. First, onboarding stops proposing a builder per area of the code. Every project gets one `developer` builder profile, and each area's rules move into nested AGENTS.md files plus a filled-in Commands section. That way every agent, including the Lead, the reviewer and a plain Claude Code window, sees the same context. Saturn's own repo is migrated the same way.

Second, a new `/rate-repo` skill ships inside Saturn and works in every project. The Lead reads the repo the way a new agent would and scores it 0–100 for agent readiness across six fixed categories. It then posts the result with a new `post_repo_rating` tool. The app (Rate repo v6 design) and the web client show it as a native card with the score, the bands, points per category and a list of fixes you can pick. Each rating is stored so the card can show the change since the last one. Re-rate runs it again, Full report opens a markdown report, and Fix with agent starts a new chat whose first message is a prompt generated for that fix. Onboarding runs `/rate-repo` as its last step.

The work is split between two builders. A Swift builder owns Packages/SaturnCore, Saturn/, Packages/SaturnUI, .saturn/ and every AGENTS.md. The engine and the app compile against each other, so they can't be split. A web builder owns web/, including web/src/protocol.ts, and builds against the JSON contract listed below. They share no files, and web can be tested with fixtures before the daemon side exists.

## Interfaces

- Skill `rate-repo` bundled at Packages/SaturnCore/Sources/SaturnCore/Resources/Skills/rate-repo/SKILL.md and made available to every Lead session in every project. It is not written into the user's repo, and it works when the user types `/rate-repo` in a Lead chat in stream-json mode. Its contents are the rubric (what to inspect per category and how to award points), the rule that fix points never exceed the points a category is missing, and an instruction to finish by calling post_repo_rating.
- Rubric categories (fixed ids, names and maximum points): instructions 'Instructions and docs' 20 · tests 'Tests' 20 · build 'Build and run' 15 · types 'Type safety' 15 · structure 'Code structure' 15 · tooling 'Agent tooling' 15. The score is the sum of the categories. Bands: ≥85 Excellent, ≥70 Good, ≥40 Fair, otherwise 'Hard for agents'.
- Lead MCP tool `post_repo_rating` {categories: [{id, points}], fixes: [{id, title, detail, category, points, effort, where, prompt}], report: markdown, summary: string}. It is available to the Lead in every chat, not only during onboarding. The daemon validates it (known category ids, 0 ≤ points ≤ max, fix points ≤ the category's missing points, a non-empty prompt per fix), fills in the branch, HEAD commit and duration, and returns errors to the Lead the same way propose_setup does.
- Storage: a new GRDB migration adds a `repoRating` table {id, projectId, taskId, branch, commit, score, categories JSON, fixes JSON, report, summary, durationSeconds, createdAt}, plus LeadMessageKind.repoRating, whose message points to the rating id. The card's delta is the score minus the project's previous rating, with that rating's date.
- Daemon commands (mirrored in web/src/protocol.ts): `rerateRepo {taskId}` posts `/rate-repo` as a user message in the same chat. `startFixChats {ratingId, fixIds[]}` creates one new chat per fix, using createRequest, whose first user message is the fix's prompt, and returns the new chat ids. `repoRating {ratingId}` returns the full rating including the report.
- JSON contract that the web client builds against: the repoRating message payload is {ratingId, score, band, previous: {score, createdAt} | null, branch, commit, createdAt, durationSeconds, summary, categories: [{id, name, points, max}], fixes: [{id, title, detail, category, points, effort, where}]}. The report and prompts are fetched only through `repoRating`.
- macOS app: a RepoRatingCard in Saturn/Views/Lead that matches the Rate repo v6 artboard: the arc gauge with the band, points per category with a lighter 'with picked fixes' overlay, fix rows with a checkbox, points pill, category, effort, file and a Fix with agent button, plus a footer with 'With N picked: X → Y', Re-rate, Full report (a sheet that renders the markdown) and 'Fix N with agents'. A fix whose chat was started shows 'Started' and links to that chat. Light and dark.
- Web client: the same card in web/src/screens/Chat.tsx (a `repoRating` case), working at phone width, with Full report in a drawer and the same actions.
- Onboarding (Resources/Onboarding/onboarding.yaml, plus the SetupProposal and propose_setup schemas): step 5 proposes exactly one builder profile with the id `developer` plus checkers for review and QA. A new step finds the build, lint and test commands, runs them, and writes the ones that work into AGENTS.md `## Commands`, along with Conventions and Gotchas. propose_setup gains `area_docs: [{path, body}]`, which writes nested `<area>/AGENTS.md` files with each area's rules, and the setup card lists them. A final step runs `/rate-repo` once the user has applied the setup.
- Saturn's own setup: .saturn/agents/developer.yaml replaces core-builder.yaml, macos-app-builder.yaml and web-builder.yaml. The saturn-delivery plan step assigns tasks to `developer`. Their rules move into Packages/SaturnCore/AGENTS.md, Saturn/AGENTS.md (which also covers Packages/SaturnUI) and web/AGENTS.md, and the root AGENTS.md `## Commands` is filled in.

## Out of scope

- Migrating projects that were onboarded before this change to a single developer (they keep their profiles until they run onboarding again).
- Changing the bundled crew templates (django-react, led-squad and others).
- Fix chats that start a run on their own: each fix chat opens with the prompt and then follows the normal Lead flow.
- Scoring with deterministic checks: the score is the Lead's judgment, guided by the rubric.
- A ratings-history chart or a project-page widget; history appears only as the delta on the card.

## Acceptance criteria

- [ ] Typing `/rate-repo` in any project's Lead chat makes the Lead rate the repo and post a repo-rating card, and nothing is written into the project's repo.
- [ ] The card's score equals the sum of its six category points, each category stays within its maximum, the band matches the thresholds, and fixes are ordered by points from highest to lowest.
- [ ] post_repo_rating rejects unknown categories, points above the maximum, fix points above what the category is missing, and fixes without a prompt, and returns readable errors to the Lead.
- [ ] Every rating is stored. The second rating in a project shows '+N since <date>' (or −N) relative to the first, and the first rating shows no delta.
- [ ] Picking or unpicking fixes updates the overlay and the 'X → Y' footer live, capped at 100.
- [ ] Fix with agent on one fix creates exactly one new chat whose first user message is that fix's prompt. 'Fix N with agents' creates N chats. Started fixes show 'Started' with a link to their chat in the app and on the web.
- [ ] Re-rate posts `/rate-repo` in the same chat and a new card appears. Full report opens the markdown report in the app (sheet) and on the web (drawer).
- [ ] Onboarding a fresh test repo proposes exactly one builder profile with the id `developer`, writes a verified `## Commands` section and nested AGENTS.md files for the areas it finds, and finishes by posting a repo-rating card.
- [ ] In Saturn's repo, .saturn/agents holds developer, code-reviewer and qa-tester only. The saturn-delivery workflow loads and validates with them, and Packages/SaturnCore/AGENTS.md, Saturn/AGENTS.md and web/AGENTS.md hold the rules from the old area profiles.
- [ ] The card matches the Rate repo v6 design in the macOS app (light and dark) and on the web at phone width.
- [ ] `swift test --package-path Packages/SaturnCore` and `npm test` / `npm run build` in web/ pass, with new unit tests for rating validation, the score, band and delta logic, startFixChats, onboarding's single-developer output, and the web card.

## Verification

Build with `xcodegen generate` and `xcodebuild -scheme Saturn build`, then launch Saturn. Then:

1. Open a project, type `/rate-repo` in a Lead chat and check that the card appears with consistent numbers.
2. Pick and unpick fixes, then press Fix with agent on one fix and 'Fix 2 with agents'. Confirm the new chats open with the generated prompts.
3. Press Re-rate and confirm a second card shows the delta.
4. Open Full report.
5. Repeat the card checks in Saturn Remote at phone width.
6. Onboard a fresh scratch repo with two areas (for example a small Python backend and a JS frontend). Confirm the setup card proposes one `developer`, a Commands section and nested AGENTS.md files, and that onboarding ends with a rating card.
7. Run both test suites.

Screenshots: the card and the report in light and dark in the app, and the card and drawer on the web at phone width.
