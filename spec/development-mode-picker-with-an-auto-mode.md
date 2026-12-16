---
title: Development mode picker with an Auto mode
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "Adds PlanMode.auto, its routing, guide text, chat defaults and tests in Packages/SaturnCore", model: opus, model_reason: Engine and tool-contract change that controls auto-merge}
  - {role: developer, name: Mac Dev, reason: "Development labels and the Auto option in PlanModePicker, plus render-view fixtures and screenshots", model: sonnet, model_reason: Small SwiftUI change against the frozen contract}
  - {role: developer, name: Web Dev, reason: "Adds 'auto' to protocol.ts/records.ts and the Development labels in Composer.tsx, plus tests and screenshots", model: sonnet, model_reason: Small React change against the frozen contract}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the three branches against the contract, especially that only inline create_task in Auto gets autoMerge", model: opus, model_reason: Auto-merge routing needs a careful review}
  - {role: qa-tester, name: QA, reason: "Runs the touched suites, both builds and screenshots, and drives an Auto chat through the daemon", skills: [qa-engineer], model: sonnet, model_reason: Runs a defined checklist}
owner: ""
linked_runs: [169]
created: 2026-12-16
brief: "The mode picker now reads \"Development: Spec\", \"Development: Vibe\" or \"Development: Auto\". In Auto, the Commander and General draft a spec for medium/large work, and create small tasks the Vibe way (auto-merge), saying in one line which path they took. A first chat with nothing to inherit starts in Auto."
---

## Summary

Today `PlanMode` is `spec | vibe`. Its picker label shows just "Spec" or "Vibe" (Mac `PlanModePicker`, web `MODE_OPTIONS` in `Composer.tsx`), while the grill picker reads "Grill: High". This change prefixes the mode labels with "Development: " and adds a third mode, `auto`, for Commander and General chats. In Auto, the agent decides per piece of work. It drafts a spec with draft_spec, which you approve as in Spec mode, when the work spans more than one area (engine/app/web), changes a daemon protocol, a migration or permissions, or touches about 10 or more files. Otherwise it calls create_task inline the Vibe way, and the task auto-merges exactly like Vibe. These rules guide the agent's judgement; they aren't a hard classifier. Simple commands and quick work it still does itself. Before a Vibe-path create_task in Auto it says one line naming the path it took, such as "Small change, running it in Vibe." It does the same before a spec: "Medium/large change, drafting a spec." Tool routing in Auto: both draft_spec and create_task are allowed. create_task with inline fields takes the Vibe path (autoMerge = true, workers pre-approved). create_task with a draft_id takes the Spec path (the draft must be approved). The SSH-host refusal for Vibe in the General still applies, and in Auto its message tells the agent to use draft_spec for that project. Defaults: a new Commander or General chat still inherits the previous chat's mode. A chat with no previous chat to inherit from is created with `planMode = auto`. Existing chats with a nil planMode keep resolving to spec, so nothing changes under the user. Three builders own disjoint areas against the frozen contract below. Core Dev owns Packages/SaturnCore: PlanMode, PlanGuide text, TaskRouting / Handoff tool descriptions and schemas, chat creation defaults and tests. Mac Dev owns Saturn/Views/Chat/PlanModePicker.swift, any Mac caller and the render-view fixtures. Web Dev owns web/src (protocol.ts, records.ts, Composer.tsx) and web/test. Task 236 also edits AgentRuntime+Guides.swift, and the merge agent resolves that overlap.

## Interfaces

- SaturnCore `PlanMode: String, Codable, CaseIterable { case spec, vibe, auto }`; JSON values exactly "spec" | "vibe" | "auto"; `title` stays "Spec" | "Vibe" | "Auto"; new `pickerLabel` = "Development: " + title
- Daemon command `chat.setPlanOptions` accepts planMode "auto" (shape unchanged): `{ chatID, planMode: "spec"|"vibe"|"auto"|null, grillLevel }`; the Saturn note says 'the user switched to Auto mode' plus the Auto guide text
- `chat.newMainChat` / `chat.newGeneralChat`: inherit planMode as today; when there is no previous chat, set planMode = "auto". `Chat.effectivePlanMode` still maps nil to .spec
- PlanGuide.mode(.auto): 'Auto mode: decide per piece of work. Draft a spec with draft_spec (the user approves it) when the work spans more than one area (engine/app/web), changes a daemon protocol, migration or permissions, or touches about 10+ files. Otherwise call create_task with the work inline (title, brief, summary, acceptance_criteria, workers); it runs and merges without the user's approval. Do quick work and simple commands yourself. Before either, say in one line which path you took, e.g. "Small change, running it in Vibe."'
- TaskRouting in auto: draft_spec allowed; create_task with inline fields → Vibe path (autoMerge = true, workers pre-approved, same SSH refusal pointing at draft_spec); create_task with draft_id → Spec path (approval required). Spec and Vibe behaviour unchanged
- create_task / draft_spec tool descriptions mention Auto mode
- Mac `PlanModePicker`: trigger and menu items show `pickerLabel` ("Development: Spec" etc.), accessibility label "Development: <title>", three options, help text covering Auto
- web: `PlanMode = 'spec' | 'vibe' | 'auto'` in protocol.ts; records.ts accepts 'auto'; Composer MODE_OPTIONS labels 'Development: Spec' | 'Development: Vibe' | 'Development: Auto'; select aria-label 'Development mode'

## Out of scope

- Pilot task chats (no picker, unchanged)
- A hard, code-based classifier of task size
- Changing existing chats whose planMode is nil
- Changing autoMerge on a task after creation
- Vibe-path tasks on SSH hosts

## Acceptance criteria

- [ ] The Mac picker shows "Development: Spec", "Development: Vibe" and "Development: Auto", and selecting Auto saves planMode "auto" through chat.setPlanOptions
- [ ] The web picker shows the same three labels and sends "auto"
- [ ] In an Auto chat, the launch guide and the switch note contain the Auto guide text, with the medium/large rules and the one-line path announcement
- [ ] In an Auto chat, create_task with inline fields creates an autoMerge task with pre-approved workers; draft_spec works and its approved draft creates a normal task through create_task with draft_id
- [ ] Spec and Vibe chats behave exactly as before (existing tests pass)
- [ ] A first Commander or General chat in a project with no previous chat starts in Auto; a later new chat inherits the previous mode; an existing chat with nil planMode still resolves to Spec
- [ ] Unit tests cover the auto routing, the defaults and the guide text in SaturnCore, plus the web Composer labels; the touched SaturnCore suites and `npm test` pass under timeout, and `npm run build` and the unsigned app build succeed
- [ ] Screenshots: render-view light and dark of the composer with "Development: Auto", and web phone width via npm run screenshots

## Verification

Run the filtered SaturnCore suites for plan options, TaskRouting and guides. Through the daemon, create a fresh project chat and check planMode is auto. In that chat, call create_task inline and check the task has autoMerge, then call draft_spec and check a card is posted. Switch to Spec and Vibe and check today's behaviour. Build the Mac app unsigned, take render-view screenshots of the picker in light and dark, and run web npm test, npm run build and npm run screenshots.
