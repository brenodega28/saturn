---
title: "Rename the agent tiers: General → Commander → Pilot → Crew"
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer, reason: "Does the cross-cutting rename, migration, aliases and settings hint in one branch, since every area depends on the renamed core types and raw values", model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks the migration's safety, alias coverage for old configs and protocol compatibility, and looks for leftover names", model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Migrates a copy of the real database, runs a task end to end and checks an old-config project", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [75]
created: 2026-12-10
---

## Summary

Saturn has three kinds of Lead today, all called "Lead": the global Lead (all projects), the project's main Lead chat, and each task's sub-lead. The global Lead has its own role `global-lead`. The other two share the role `lead` and `AgentKind.lead`, and are told apart only by the chat's kind. This change gives each tier its own name, matching Saturn's space theme, all the way down to ids, config keys and the database:

- **General** (`general`): the cross-project chat. It was the global Lead.
- **Commander** (`commander`): a project's main chat. It was the main Lead.
- **Pilot** (`pilot`): runs one task. It was the sub-lead.
- **Crew**: the workers (Developer, Code Reviewer, QA Tester and builder/checker profiles) keep their names. The worker layer is now called "crew" in UI copy, matching the existing `crew/` branch prefix.

**Code.**
- `AgentKind.lead` splits into `.general`, `.commander` and `.pilot`, each with its own built-in role definition. Each role keeps its current prompt and tools, reworded.
- Types, files and functions named after Lead are renamed: for example `LeadChat`, `LeadMessage`, `LeadBadge`, `PinnedLeadRow`, `GlobalLead`, `wakeMainLead` and `leadSession`.
- System prompts ("You are Lead…"), tool descriptions, notes, sidebar and header copy, accessibility labels, AGENTS.md files and the Saturn skill docs all use the new names.

**Data.** A GRDB migration does the following:
- Renames the `leadMessage` table to `chatMessage`.
- Rewrites `agent.role` and `agent.kind`. Role `lead` in a kind=chat request becomes `commander`, in a kind=task request becomes `pilot`, and `global-lead` becomes `general`.
- Renames agent display names like "Lead 58" to "Commander 58" or "Pilot 58".
- Rewrites stored note titles or JSON that embed the word `lead` as an id.

The protocol mirror (`web/src/protocol.ts`, `records.ts`, `sqlite.ts`) changes with it.

**Config.** The new keys are canonical: `agent: pilot` in workflow plan steps, `commander`, `pilot` and `general` in `role_models`, `role_permission_modes` and `permissions.yaml` profile ids, and `.saturn/roles` / `agents` ids. Old keys (`lead`, `global-lead`) keep working as read-time aliases, because other projects (for example ~/code/monorepo) still use `agent: lead`. Saturn shows a one-line "uses old names" hint in Project settings, with a button that rewrites that project's `.saturn` files. This repo's `.saturn` files are rewritten as part of the change.

**Timing and workers.** This touches about 157 files and roughly 1,600 occurrences across SaturnCore, the app, SaturnUI and web, so it will collide with any branch in flight. Start it only once tasks 141 and 143 and the merge queue (if approved) have merged. One developer builds it, because every area depends on the renamed core types and raw values. A reviewer and QA check it.

## Interfaces

- `AgentKind`: `.general`, `.commander`, `.pilot`, `.builder`, `.checker` (raw values 'general', 'commander', 'pilot', …); decoding 'lead' maps by chat kind and 'global-lead' to .general; `name` returns General / Commander / Pilot
- Built-in roles `general`, `commander`, `pilot` (RoleDefinition); `.saturn/roles/<id>.yaml` and `agents/` profiles accept the new ids; `lead` and `global-lead` read as aliases
- Workflow YAML: `agent: pilot` for plan steps; `agent: lead` still parses as pilot
- Config keys: `role_models.{general,commander,pilot}`, `role_permission_modes.{…}`, permissions.yaml profile ids `general`, `commander`, `pilot` (aliases `lead`, `global_lead`)
- DB migration `v35-agent-tiers`: table leadMessage → chatMessage; agent role/kind/name rewrite by chat kind; idempotent and covered by AppDatabaseTests.migratesAllTables
- Renamed Swift types and files (for example LeadChat → CommanderChat or ChatSession, LeadMessage → ChatMessage, GlobalLead → General, PinnedLeadRow → CommanderRow, LeadBadge → CommanderBadge); the developer lists the full rename map in the report
- Protocol: command and field names containing lead are renamed (for example `chat.globalChat` → `chat.generalChat`, `leadIsWorking` → `commanderIsWorking`), with the old command names accepted by the daemon for one release; web/src mirrors every change
- Project settings: an 'Uses old agent names' hint with an 'Update .saturn files' button that rewrites lead → commander/pilot and global-lead → general in that project's config

## Out of scope

- Changing what any tier does (tools, permissions, prompts beyond the rename)
- Renaming the crew worker profiles (Developer, Code Reviewer, QA Tester) or the `crew/` branch prefix
- Rewriting other projects' .saturn files automatically without the user clicking the button
- Renaming historical spec documents in spec/ (they keep the words used at the time)

## Acceptance criteria

- [ ] The sidebar shows 'General · All projects' at the top and 'Commander' rows per project; task chats are headed by 'Pilot'; crew agents keep their names; macOS and Saturn Remote match
- [ ] System prompts, tool descriptions, notes (for example 'Message from the Commander of …'), accessibility labels and AGENTS.md use the new names; `rg -wi 'lead' Packages Saturn web/src` finds only migration and alias code, plus words like 'leading'
- [ ] AgentKind, roles, workflows, config keys and permission profiles use general, commander and pilot; this repo's .saturn files are rewritten
- [ ] Old configs still work: a project whose workflow says `agent: lead` and whose permissions.yaml has `id: lead` runs a task with no errors (test with a fixture copy of ~/code/monorepo/.saturn)
- [ ] The Project settings hint appears for a project with old names, and its button rewrites the files so that the hint disappears
- [ ] After the migration on a copy of the real database, every chat, task, message and agent is still there; agents show as Commander N or Pilot N by their chat kind, the General chat and its history open, and task reports still land in the right chat
- [ ] An older Saturn Remote build that still calls `chat.globalChat` keeps working for one release
- [ ] `swift test --package-path Packages/SaturnCore` (touched suites under timeout plus AppDatabaseTests), `xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO`, and in web/ `npm test` and `npm run build` pass, with no new compiler warnings

## Verification

Back up the database and run the migration on a copy of ~/Library/Application Support/Saturn's database. Check the row counts, the agent role and name rewrite by chat kind, and that the chatMessage rows equal the old leadMessage rows. Build, then open the app. Check the General row, the Commander rows, a task chat headed by Pilot, notes and prompts (read a new agent's first prompt). Run a tiny task in this repo end to end. Open ~/code/monorepo (old names): confirm that it still runs, the hint appears, and the button rewrites its .saturn files. Check Saturn Remote at phone width. Run `rg -wi lead` to confirm only alias and migration code remains. Attach light and dark macOS renders and web screenshots.
