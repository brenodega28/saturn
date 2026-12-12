---
title: Mode picker (Spec / Vibe) and Grill level picker in the composer
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "PlanMode, GrillLevel, Chat fields and migration, chat.setPlanOptions, new-chat inheritance, guide text, vibe create_task and draft_spec refusal, and the autoMerge engine behavior. Owns Packages/SaturnCore", model: opus, model_reason: "Engine, protocol, migration and tool-contract work"}
  - {role: developer, name: Mac App Dev, reason: "PlanModePicker and GrillLevelPicker in the ChatComposer, NewChatOptions, workspace send helpers and render-view fixtures. Owns Saturn/ and tools/render-view", model: sonnet, model_reason: UI against the frozen command contract}
  - {role: developer, name: Web Dev, reason: "protocol.ts and records.ts additions, Composer pickers, tests and screenshots. Owns web/", model: sonnet, model_reason: UI against the frozen command contract}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks all three branches against the contract, especially autoMerge safety (only vibe-created tasks, checks still gate) and the tool refusals", model: opus, model_reason: Auto-merging without approval needs careful review}
  - {role: qa-tester, name: QA, reason: "Merges, runs the touched suites and both builds, reviews screenshots, and drives a vibe task through the daemon to the merge queue", skills: [qa-engineer], model: sonnet, model_reason: Runs the defined checks}
owner: ""
linked_runs: [112]
created: 2026-12-12
brief: "Commander and General composers get two new pickers to the left of the model picker. The Grill level picker (Low / Default / High) sets how much the agent questions you before acting. The Mode picker sets Spec mode (today's spec flow) or Vibe mode (no spec: the Commander creates the task straight from the conversation, and the task auto-approves and merges at the end). Both pickers ship in the Mac app and in Saturn Remote."
---

## Summary

Each Commander and General chat gains two saved settings, stored on the chat record next to chatModel and chatEffort: `planMode` (spec or vibe) and `grillLevel` (low, default or high). A new main or General chat inherits both from the previous one in the same project, the same way the model picker carries over.

Grill level becomes a paragraph in the chat owner's guide at launch, and a Saturn note when you change it mid-chat:
- **Low:** if you're confident you understood, go ahead without asking.
- **Default:** ask when something important is unclear, and assume the answers to small questions.
- **High:** assume nothing, and ask about every doubt before drafting or creating work.

Spec mode is today's flow: draft_spec, then you approve on the card or page.

Vibe mode skips the spec. The Commander calls `create_task` with the work described inline, and no review page or card is shown. Saturn writes the spec file for the Pilot and checkers from those fields, so the pipeline is unchanged. The task is created with `autoMerge = true`:
- Its plan isn't held for approval.
- Gate holds that would wait on you are decided by the Pilot.
- The final "You approve" step passes on its own, and the task joins the merge queue.

The merge agent still resolves conflicts, and any `ask_human` from an agent still reaches you. A task keeps the autoMerge value it was created with, even if you later switch the chat back to Spec.

Pilot task chats show neither picker. Three builders own disjoint areas against the frozen contract below:
- SaturnCore (engine, tools, storage)
- the Mac app composer
- the web composer

## Interfaces

- New SaturnCore enums: `PlanMode: String, Codable { case spec, vibe }` and `GrillLevel: String, Codable { case low, standard = "default", high }`. The JSON values are exactly "spec" | "vibe" and "low" | "default" | "high".
- New Chat record fields (table `task`, appended migration): `planMode TEXT NULL` and `grillLevel TEXT NULL`, where nil means spec and default; plus `autoMerge BOOLEAN NOT NULL DEFAULT 0`. They're replicated to clients like the other chat columns. Web `records.ts` Chat gains `planMode: 'spec' | 'vibe' | null`, `grillLevel: 'low' | 'default' | 'high' | null` and `autoMerge: boolean`.
- New daemon command `chat.setPlanOptions`, `{ "chatID": Int64, "planMode": "spec" | "vibe" | null, "grillLevel": "low" | "default" | "high" | null }`. A null field leaves that setting unchanged, and the response is empty. It's allowed only on main (Commander) and General chats; other chats get the error "Plan options apply to Commander and General chats only". When a value changes and the owner session exists, Saturn queues a note for the owner: "Saturn note (not written by the user): the user switched to <Vibe|Spec> mode / set the grill level to <High|Default|Low>." followed by the level's guide text.
- `chat.newMainChat` and `chat.newGeneralChat` copy `planMode` and `grillLevel` from the project's previous main chat (or General chat).
- Guide text, added in `AgentRuntime+Guides.swift` for Commander and General chat owners. There is one grill paragraph per level, worded as in the summary. The mode paragraph for Spec mode is the current flow. For Vibe mode: "Vibe mode: don't call draft_spec. When the work is clear enough for your grill level, call create_task with title, brief, summary, acceptance_criteria and workers; the task runs and merges without the user's approval."
- Changed tool `create_task`. It gains optional `title`, `brief`, `summary`, `acceptance_criteria: [String]`, `interfaces: [String]`, `out_of_scope: [String]`, `verification` and `workers` (same shape as draft_spec workers) inputs. With `planMode == vibe`, these inline fields are required and `draft_id` is ignored: Saturn renders a spec markdown file from them (same renderer as draft_spec, never opening Lavish or posting a card), and creates the task with `autoMerge = true` and the listed workers pre-approved. With spec mode, the current behavior is unchanged, and passing inline fields returns an error telling the agent to use draft_spec. `draft_spec` in a vibe chat returns the error "This chat is in Vibe mode: call create_task with the work inline instead." The General passes `project` the same way it does for draft_spec.
- Engine behavior for `autoMerge` tasks. The plan step needs no user approval. Gate holds that would otherwise wait for the user go to the task's Pilot, which resolves them with the existing `resolve_run_hold`. The `approve` pipeline step completes automatically with outcome `approved` and the note "Auto-approved (Vibe mode)", then enqueues in the MergeQueue as usual. Checks that exhaust their rounds still stop and wait for the user.
- Mac app: `PlanModePicker` and `GrillLevelPicker` views (new files in Saturn/Views/Chat/) sit left of `ModelPicker` in ChatComposer, ordered Grill, Mode, Model. They're shown only when the chat (or new-chat draft) is a Commander or General chat. Each is a compact menu button styled like ModelPicker, with its label showing the current value (for example "Spec" or "Vibe", and "Grill: High"), and it sends `chat.setPlanOptions`. A new-chat draft holds the values in `NewChatOptions` and sends them after the chat is created.
- Web: `web/src/protocol.ts` adds `chat.setPlanOptions` with the exact shape above. `components/Composer.tsx` renders the same two pickers left of the model control for main and General chats only, using the same labels.

## Out of scope

- Pilot task chats: no pickers, and their behavior is unchanged
- Changing autoMerge on a task after it is created
- Auto-resolving merge conflicts beyond what the merge agent already does
- Auto-answering agents' ask_human questions in Vibe mode
- A project-wide default setting in Settings (per-chat inheritance only)

## Acceptance criteria

- [ ] Commander and General composers show the Grill level picker, then the Mode picker, then the model picker, in the Mac app and in the web client. Pilot task chats show neither.
- [ ] Picking a value persists it on the chat (it survives a reload or app restart), and a new main or General chat starts with the previous chat's values
- [ ] Changing either value mid-chat queues the Saturn note for the owner, and a fresh owner session's guide contains the paragraphs for the current level and mode (unit tests on the guide text)
- [ ] In a vibe chat, `draft_spec` is refused with the Vibe mode error, and `create_task` with inline fields creates a task with a rendered spec file, `autoMerge = true` and the listed workers, with no spec card or Lavish page
- [ ] In a spec chat, `create_task` with inline fields is refused, and the current draft-then-approve flow is unchanged (existing tests still pass)
- [ ] An autoMerge task runs plan, build, checks and checkers without waiting on the user. Its gate holds go to the Pilot, its approve step auto-completes with "Auto-approved (Vibe mode)", and it joins the merge queue. This is covered by an engine test with fake agents.
- [ ] When an autoMerge task exhausts its checker rounds, it still stops and waits for the user
- [ ] Switching a chat from Vibe back to Spec doesn't change the autoMerge of tasks it already created
- [ ] `chat.setPlanOptions` on a task chat returns the stated error
- [ ] `web/src/protocol.ts` and `records.ts` match the frozen shapes, npm test and npm run build pass, and web screenshots at phone width show the pickers
- [ ] Light and dark render-view screenshots of the Mac composer show both pickers in a Commander chat and none in a Pilot chat
- [ ] Targeted SaturnCore suites (Handoff, ChatSession, pipeline or engine, migrations) pass under timeout, and the unsigned agent build succeeds

## Verification

Core Dev adds unit and engine tests for:
- the migration and fields, and `chat.setPlanOptions`
- inheritance on new chats
- the guide text
- vibe create_task and spec-mode refusals
- an end-to-end autoMerge run with fake claude agents reaching the merge queue

Mac App Dev builds unsigned and renders the composer fixtures for Commander, General, Pilot and new-chat draft in light and dark. Web Dev runs npm test, npm run build and npm run screenshots.

QA merges all three branches, runs the touched suites and both builds, and drives `chat.setPlanOptions` plus a vibe create_task through the daemon (or the demo), confirming the task auto-approves into the merge queue.

You then try it for real: set Vibe in a Commander chat, ask for a small change, and watch it merge without a spec card.
