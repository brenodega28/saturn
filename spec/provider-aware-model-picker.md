---
title: Provider-aware model picker
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: builder, name: Swift Dev, reason: "Builds the catalog, the role_models override, the ModelPicker and all three UI placements. One task because every placement depends on the same picker and catalog.", model: opus}
  - {role: checker, name: QA, reason: "Runs tests and the app build, and checks persistence and spawn behavior end to end", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [44]
created: 2026-12-01
---

## Summary

Replace the hard-coded Lead model menu with one reusable ModelPicker backed by a provider-aware catalog in SaturnCore. Today models are hard-coded in three places (AppModel.leadModels, AgentModel, ModelCatalog), and each surface shows them differently. The new catalog groups models by provider. Only Claude (provider id "claude-code", the id RoleDefinition.provider already uses) is registered now; adding a provider later means registering one more entry and changing no view code. The picker goes in three places: (1) the chat composer, replacing ModelMenu to the left of the send button and keeping the Effort section; (2) each card on the project's Agents page; (3) each row on Project Settings › Roles. Roles are built in (Lead, Builder, Checker) and have no files, so a role's model choice is saved as a per-project override in .saturn/project.yaml (role_models). A profile agent's choice is saved to its .saturn/agents/<id>.yaml.

## Interfaces

- SaturnCore `ModelProvider` (id, title, models: [ModelOption]) and `ModelOption` (id, title, detail, provider id). `ModelCatalog.providers` is the registry, with Claude only: opus, sonnet, haiku, fable aliases plus the pinned full IDs from `ModelCatalog.fullNames`. `ModelCatalog.option(for:)` and `provider(for:)` resolve a stored model string. The existing `isValid`, `title` and `suggestions` keep working.
- `ProjectPreferences.roleModels: [String: String]`, stored as `role_models` in .saturn/project.yaml. `ProjectConfig.roles`, `lead` and `role(id:)` apply the override on top of `builtInRole.model`.
- SwiftUI `ModelPicker(selection: String, onSelect: (String) -> Void, effort: Binding<LeadEffort>? = nil)` in a shared view file. It is a Menu with one section per provider, pinned versions in a submenu, and an optional Effort section. The label shows the model title (and effort when given).
- DaemonWorkspace `setRoleModel(_ model: String, role: AgentKind, in: Project)` and `setProfileModel(_ model: String, profile id: String, in: Project)`. They write through the existing daemon config/file-write path and refresh the config.
- Remove `AppModel.leadModels` and the private `ModelMenu` in LeadComposer.swift. Their descriptions move into the catalog as `detail`.

## Out of scope

- Adding any non-Claude provider or calling another provider's API
- Changing the model of a running agent session from the Agents page (the choice applies to agents started later)
- Per-workflow-step model editing in WorkflowInspector, which keeps its own field
- The web/mobile client
- The New Agent sheet's free-text ModelField (it may reuse the catalog for suggestions but keeps its UI)

## Acceptance criteria

- [ ] The chat composer shows the new ModelPicker to the left of the send button (and stop button) instead of ModelMenu, for both new chats and existing ones. Choosing a model or an effort behaves as before: workspace.setLead is called, and an existing chat persists the choice.
- [ ] The picker lists models grouped under a "Claude" provider header, each with a short detail line. Pinned full IDs appear in a submenu. The current model shows a checkmark.
- [ ] Each card on the Agents page has a ModelPicker in place of the plain model text. Picking a model for Lead, Builder or Checker writes role_models to .saturn/project.yaml. Picking one for a profile agent updates the model field in .saturn/agents/<id>.yaml. The card shows the new model after the config reloads.
- [ ] Each row on Project Settings › Roles has a ModelPicker in place of the static model label, and it saves the same role override, so both pages always agree.
- [ ] Agents started after a role override use the overridden model: spawning a Builder after setting builder to opus launches with --model opus. A new chat's Lead defaults to the lead override.
- [ ] A model string stored in config that the catalog doesn't know (e.g. claude-opus-4-1) still shows its raw id in the picker label and stays selectable as current.
- [ ] SaturnCore tests cover the catalog grouping and lookup, role_models parse/encode round-trip, and the override applied by ProjectConfig.roles. ModelCatalogTests still pass.
- [ ] `swift test` in Packages/SaturnCore passes and the Saturn app builds with xcodebuild.

## Verification

Run `swift test` in Packages/SaturnCore and build the Saturn scheme with xcodebuild. In the running app: open a chat, check that the model picker sits left of send, and switch the model and effort. Open the project's Agents page and change Builder's model to Opus, then confirm .saturn/project.yaml has role_models.builder: opus and that Settings › Roles shows Opus for Builder. Change a profile agent's model and confirm its YAML changed. Start a builder and confirm its launch uses the overridden model.
