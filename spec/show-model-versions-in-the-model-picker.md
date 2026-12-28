---
title: Show model versions in the model picker
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine + macOS dev, reason: "ModelCatalog, init-event recording, persistence, daemon payload and the macOS picker (ModelPicker*/AppModel)", model: opus, model_reason: "Engine state, persistence and daemon protocol work"}
  - {role: developer, name: Web dev, reason: "web/src protocol.ts, format.ts and Composer picker against the frozen claudeModelVersions contract", model: sonnet, model_reason: Small client change against a frozen contract}
  - {role: code-reviewer, name: Reviewer, reason: Checks both branches against the spec and contract, model: sonnet, model_reason: "Small, well-scoped diff"}
  - {role: qa-tester, name: QA, reason: "Runs the touched suites, builds unsigned and checks the screenshots", model: sonnet, model_reason: Targeted suites and screenshots}
owner: ""
linked_runs: [110]
created: 2026-12-28
brief: "The model picker shows versions: \"Opus 5.5\" instead of \"Opus\", and \"Opus 5.5\" instead of \"claude-opus-5-5\" for pinned models. Each short name starts from a hardcoded default version and switches to the version the Claude CLI actually reports."
---

## Summary

Alias rows in the model picker (Opus, Sonnet, Haiku, Fable) show no version because the claude CLI decides which model each alias points to. Pinned rows show raw IDs like `claude-opus-5-5`, and the pinned list is stale (it has `claude-fable-5-1`; Fable 5.2 is out). This change adds a hardcoded alias → full model ID map to `ModelCatalog` (opus→claude-opus-5-5, sonnet→claude-sonnet-5-5, haiku→claude-haiku-5-5, fable→claude-fable-5-2) and updates `fullNames` to include `claude-fable-5-2`. The daemon records the `model` field from each Claude `system/init` event (already parsed into `SessionInfo.model`) for the alias that session was launched with, persists it, and publishes the resulting map to clients, overriding the hardcoded default. Titles are formatted from full IDs: `claude-<family>-<major>-<minor>` → "<Family> <major>.<minor>" (e.g. `claude-opus-5-5` → "Opus 5.5", `claude-fable-5-2` → "Fable 5.2"). If an ID doesn't match that pattern, the raw ID is shown. Both the macOS picker and the web client's picker and model labels use these titles.

## Interfaces

- SaturnCore `ModelCatalog.defaultAliasVersions: [String: String]` = ["opus": "claude-opus-5-5", "sonnet": "claude-sonnet-5-5", "haiku": "claude-haiku-5-5", "fable": "claude-fable-5-2"]
- SaturnCore `ModelCatalog.fullNames` = ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"] (the 5-1 entry is replaced)
- SaturnCore `ModelCatalog.displayTitle(forFullID:) -> String`: `claude-<family>-<major>-<minor>[-suffix]` → "<Family> <major>.<minor>", otherwise the raw id
- SaturnCore `ModelCatalog.claude(aliasVersions: [String: String]) -> ModelProvider` and `providers(antigravityModels:claudeAliasVersions:)`: alias rows use title displayTitle(version) and keep their existing detail; pinned rows use displayTitle(id) with detail "Pinned". `title(for:)` follows the same rules
- Daemon: when a Claude session's `system/init` event reports a `model` that starts with `claude-` and the session was launched with an alias (opus/sonnet/haiku/fable), record alias → reported model in runtime state, persist it across daemon restarts, and publish it to clients
- Wire field (frozen contract): `claudeModelVersions` — JSON object mapping alias to full model id, e.g. {"opus":"claude-opus-5-5","fable":"claude-fable-5-2"}. It holds only observed overrides; clients merge it over the hardcoded defaults. It goes in the same daemon payload that already carries the Antigravity model list / environment to clients, is optional and is omitted when empty
- web `src/protocol.ts`: `claudeModelVersions?: Record<string, string>` on that payload; web `format.ts` gets the same default map, the fullNames list and the same title formatter, and the Composer picker and model labels use them

## Out of scope

- Changing which model an alias launches (the CLI still resolves aliases)
- Antigravity model titles
- Fetching a model list from the Anthropic API
- Version detection for full-ID (pinned) sessions

## Acceptance criteria

- [ ] With no observed versions, the macOS picker lists "Opus 5.5", "Sonnet 5.5", "Haiku 5.5", "Fable 5.2" as alias rows, with their existing descriptions
- [ ] Pinned rows read "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5" with detail "Pinned"; `claude-fable-5-1` is no longer listed
- [ ] Selecting an alias row still stores the alias (e.g. `opus`), not the full id
- [ ] After a session launched with `opus` reports `model: claude-opus-5-6` in its init event, the alias row reads "Opus 5.6" in the macOS app and the web client, and still does after a daemon restart
- [ ] An unrecognised id format (e.g. `claude-foo`) shows the raw id
- [ ] Search still matches by alias, full id and new title ("opus", "5.5" and "claude-opus-5-5" all find Opus)
- [ ] The chat header / composer model label shows the versioned title wherever it showed "Opus" before, on both clients
- [ ] Unit tests cover displayTitle, the default/override merge and the init-event recording; the SaturnCore and web suites pass

## Verification

Unit tests in SaturnCore (ModelCatalog titles and merge, recording from a fake claude init event with a different model, persistence across a runtime reload) and in web (format and merge, protocol decode). Unsigned app build plus `scripts/render-view` screenshots of the model picker in light and dark, with defaults and with an override fixture. `npm run screenshots` of the web composer picker at phone width. Exercise the daemon with a fake claude that reports a newer model in init and check that the published `claudeModelVersions` updates.
