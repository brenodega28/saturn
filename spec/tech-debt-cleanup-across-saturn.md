---
title: Tech-debt cleanup across Saturn
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Pipeline Dev, reason: "SaturnCore Workflow/, Handoff/, Agents/, Specs/: renames, splits, dead code, try? audit, prompt text", model: opus, model_reason: Engine refactor of the run driver and agent prompts; mistakes break every run}
  - {role: developer, name: Core Daemon Dev, reason: "The rest of SaturnCore (daemon, storage, config, remote, process, templates): dead code, splits, duplication, concurrency helpers, flaky test", model: opus, model_reason: "Daemon, storage and migration code needs care to keep the protocol and DB unchanged"}
  - {role: developer, name: Main Window Dev, reason: "Saturn/Views/V5 → MainWindow: rename, dead sidebar code, split ChatSideBarView and MachinePageView", model: sonnet, model_reason: Mechanical SwiftUI moves and splits in one folder}
  - {role: developer, name: App Dev, reason: "The rest of Saturn/ plus SaturnUI: delete dead views and members, split big views, remove duplication", model: sonnet, model_reason: UI-only deletions and view splits}
  - {role: developer, name: Web Dev, reason: "web/ and the bundled Remote/dist: unused exports, dead selectors, Chat.tsx split, working knip", model: sonnet, model_reason: "Small, well-scoped client cleanup"}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks each branch against the spec: nothing live deleted, no protocol change, no folder overlap", model: opus, model_reason: Spotting a wrongly deleted live symbol across five branches needs the stronger model}
  - {role: qa-tester, name: QA Tester, reason: "Compares baseline screenshots with the merged build and runs the full suites, the flaky-test loop and the protocol check", skills: [qa-engineer], model: sonnet, model_reason: Scripted verification; the suites do the heavy lifting}
owner: ""
linked_runs: [106]
created: 2026-12-12
brief: "Remove dead code, leftover workflow and V5 naming, duplicated blocks and oversized files across SaturnCore, the macOS app and the web client, with no change in behaviour. Five builders work in parallel, each on its own folders."
---

## Summary

Many features have changed over time, and the diagnostic found a lot of debt:
- dozens of symbols that nothing references
- production code that only tests use
- "workflow", "V5" and propose_run names left over after the fixed pipeline (task 155)
- files of 1,000 to 1,500 lines
- a handful of duplicated blocks
- 878 `try?` uses that silently swallow errors
- two copies of the same concurrency helper
- a flaky test
- a knip setup that crashes

The fix is purely structural: same features, same daemon protocol, same UI. The work splits into five builders that own separate folders so they can run in parallel:
1. SaturnCore pipeline: Workflow/, Handoff/, Agents/, Specs/.
2. SaturnCore daemon, storage and config: everything else in SaturnCore, plus its tests for those folders.
3. App main window: Saturn/Views/V5.
4. The rest of the app, plus SaturnUI.
5. The web client, plus the bundled Remote/dist.

When builder 1 renames a type it owns, it may change the one-line references in other folders. Those are trivial rename hunks that the merge agent can resolve. Renaming "request" to "chat" touches 38 files across every area, so it is a follow-up task to keep the builders from overlapping.

## Interfaces

- No daemon command names or JSON shapes change. web/src/protocol.ts stays in sync with the daemon for every command that remains.
- SaturnCore folder Sources/SaturnCore/Workflow/ is renamed to Pipeline/. Renames: AgentWorkflowDriver → AgentRunDriver, WorkflowDriver → RunDriver, WorkflowDriverError → RunDriverError, and AgentWorkflowDriver+Specs.swift → AgentRunDriver+Specs.swift.
- HandoffTool.proposeRun (MCP tool propose_run) is removed if no chat kind can still reach it. AgentRuntime.chatGuide is rewritten to match the tools each chat kind actually has: Commander uses draft_spec and create_task.
- There is one shared ResumeOnce helper in SaturnCore, replacing the copies in AntigravityUsage.swift and ChatTitler.swift.
- Saturn/Views/V5/ is renamed to Saturn/Views/MainWindow/, with Sidebar/ and Pages/ subfolders.
- web/ gets a working unused-export check: knip bumped until it runs, or `npm run unused`.

## Out of scope

- Renaming "request" to "chat" (ChatRequest*, RequestChat.swift, openRequest/RequestPage). It touches 38 files across every area, so it gets its own follow-up task.
- Any change to features, the daemon protocol, DB columns or JSON keys.
- Deleting or rewriting GRDB migrations. They may move between files but must stay byte-identical.
- Lavish's vendored resources.

## Acceptance criteria

- [ ] Builder 1 (SaturnCore pipeline: Workflow/, Handoff/, Agents/, Specs/):
- [ ] Delete unused symbols in these folders: AgentRuntime.hasRunningAgents, pinnedAgentToReuse; ClaudeLaunch.networkCommands; General.claudeTools; DryRunDriver.visitedNodes; QuestionRelay.flushAll.
- [ ] Delete production code that only tests use, together with those tests: DryRun/DryRunDriver, PlanEditing.moveTask/setSkills/removeTask/sizeDescription, ProjectOutline, ChatRequestFeed.openChatRequestsInOpenProjects/openChatRequestCount, ChatMessage.openSpecDraft/requestQuestions/chatAttachments, RunTimeline.approvedPlan, AgentWorkflowDriver.questionWindow/backgroundWork, ChatDraftStore.newDraftURL/chatDraftURL, Transcript.activeTool. Delete each one only if it lives in these folders.
- [ ] Rename Workflow/ to Pipeline/ and rename the driver types (see Interfaces).
- [ ] Delete LegacyWorkflow and WorkflowYAMLRewrite if nothing reads old workflow YAML any more.
- [ ] Fix the stale propose_run text in chatGuide, and remove proposeRun if nothing can reach it.
- [ ] Split AgentWorkflowDriver (1517 lines), Handoff.swift (1076), AgentRuntime (1004), AgentSession (844) and MergeQueue (833) so each file is under 800 lines.
- [ ] Audit `try?` in AgentWorkflowDriver, MergeQueue, SpecStore, ChatSession, LavishRuntime and AgentWorkflowDriver+Specs: failures that matter (DB, git, file writes) get logged or thrown.
- [ ] Builder 2 (the rest of SaturnCore: Daemon/, Storage/, Config/, Remote/, Process/, Usage/, Debug/, Rendering/, Workspaces/, Checks/, Quality/, Rating/, Machine/, Lavish/, Resources/Templates):
- [ ] Delete unused symbols: PermissionProfiles.knownIDs, RoleDefinition.stepKinds/isReviewer, TestingExpectations.expects, YAMLNumber.encodeNumber, DaemonClient.connectedWaiters, MachinePresentation.diagnosticsSummary, RepoRating.repoRatingMessage, RemoteDaemonInstaller.attachCommand, RemoteHost.notARepositoryExitCode, GateReport.ifEmpty, AgentTierMigration.legacyRoles, AppDatabase.defaultLocation, AppPaths.replicaState, Records.hasLiveProcess.
- [ ] Delete code only tests use: ChecksConfig.isProtected, PermissionProfiles.askMatcher, HostHealth.wrappingSummary, RepoRating.repoRatings, RunChangeSet.uncommittedFileCount, UnifiedDiff.newLineRange, ChatAttachment.imageURL. Keep the test hooks: InMemorySecretStore, FixedActionTracker, isStopped, isWatchingForOrphans, recordHostHealth, pendingTurnEndTaskIds, bufferedRunIDs, hasPendingTimers.
- [ ] Split Commands.swift (1232 lines), SaturnHost+Commands.swift (736) and AppDatabase.swift (move migrations to AppDatabase+Migrations.swift) so each file is under 800 lines.
- [ ] Remove the duplication between DaemonConnection:230-241 and ChatSession:305-316. Builder 2 extracts a helper on its own side, and builder 1 may call it after merge.
- [ ] Remove the duplication in AppRunner and ShellScript, AppDatabase 181-189 and 586-594, and ProjectConfig and RoleMigration.
- [ ] Make ResumeOnce one shared type, and merge DataBox, ErrorCollector and OutputCollector into one locked-box helper.
- [ ] Group the nonisolated(unsafe) regexes in one place.
- [ ] Move the config and name migrations into Config/Migrations/.
- [ ] Update or delete the led-squad and solo-with-review templates now that workflows are gone.
- [ ] Make DaemonConnectionPendingTests.aSuccessHoldsTheKeyUntilItSettles deterministic: it passes 10 runs in a row.
- [ ] Audit `try?` in SaturnHost, DaemonConnection, LegacyMigration and DebugTrace.
- [ ] Builder 3 (App main window: Saturn/Views/V5 only):
- [ ] Rename V5/ to MainWindow/ with Sidebar/ and Pages/ subfolders.
- [ ] Delete StatusGroup and sidebarGroups (SidebarGroups.swift), MenuBarStatus and MenuBarLabel (AlertViews), and MainWindowNavigation.selectedRequestID.
- [ ] Remove the duplication in AlertViews (5-14 and 34-43).
- [ ] Split ChatSideBarView (1233 lines) and MachinePageView (820) into subviews, each file under 800 lines, with no visual change.
- [ ] Builder 4 (the rest of Saturn/, plus Packages/SaturnUI):
- [ ] Delete Saturn/Views/ProjectView.swift.
- [ ] Delete ContextPreview, MemoryBadge, FilterChip, StatusPill and TagPill (SectionChrome), ChatView, RoleBadge, SourceDot and PermissionSummary.
- [ ] Delete AppModel+Commands.goToSection, AppModel.listeningPorts and problemCursor.
- [ ] Delete DaemonWorkspace showRequestPage, selectedOpenRequestID, projectHasPendingApprovals, runDetailID, specFiles and remoteFileSyncs.
- [ ] Delete AgentPresentation.iconChoices/colorChoices, ChangesStore.hiddenPinCount, DiffBodyView.pinTitle/cardBackground, CodeBrowser.openSelectedResult, ProjectOverview.dayLetters/projectColor and ProjectSettingsView.shortTitle.
- [ ] Delete Theme.sidebarBackground, Tokens.chatCardReserve and Tokens.workerPanel.
- [ ] Move DaemonWorkspace+TakeOver.swift next to the other DaemonWorkspace extensions.
- [ ] Remove the duplication in SectionChrome and ProjectChats, and in ModelPickerPopover.
- [ ] Split RequestChat.swift (keep its name), ModelPickerPopover, MenuCommands, RepoRatingCard and ChatComposerInput into smaller views.
- [ ] Replace DispatchQueue.main with MainActor where it's easy, and remove the stray print( calls.
- [ ] Builder 5 (web/ plus Packages/SaturnCore/Sources/SaturnCore/Resources/Remote/dist):
- [ ] Remove the unused protocol.ts exports (TASK_SUMMARIES, MACHINE_DIAGNOSTICS, FleetDestinationArgs, CreateTaskFromSpecArgs, CreatedTask, TaskSummariesArgs, RemoteTaskSummary, MessageTaskArgs, RECHECK_HOST_CAPABILITIES, RecheckHostCapabilitiesArgs, HostCapabilitiesResult, ProjectStatus, EffectiveExpectations, ProtocolMessage). Keep any whose daemon command the client really should use, with a one-line reason.
- [ ] Remove GROUPS/GROUP_TITLES (chats.ts) and selectGroups (store.ts), together with their tests.
- [ ] Drop `export` from symbols used only in their own file.
- [ ] Extract the block duplicated in ClearedHistory, RepoRatingCard and SpendLimitsPanel into one component.
- [ ] Split screens/Chat.tsx (822 lines) into components.
- [ ] Make the unused-export check work (see Interfaces).
- [ ] Rebuild Resources/Remote/dist from the cleaned web/.
- [ ] Every listed symbol is either deleted or kept, and each builder's report gives a one-line reason for each one it kept.
- [ ] No source file outside Resources is over 800 lines. No identifiers or folders named Workflow or V5 remain in SaturnCore Sources or Saturn/; DB migration names are the only exception.
- [ ] Green: swift test for SaturnCore and SaturnUI, npm test and npm run build in web/, and the unsigned xcodebuild with no new warnings.
- [ ] render-view screenshots (light and dark) of the main window, sidebar, chat, machine page and model picker, plus web phone-width screenshots, match the screenshots taken on main before the change.

## Verification

1. Before any change, QA captures baseline screenshots on main: render-view (light and dark) of the main window, sidebar, chat, machine page and model picker, plus `npm run screenshots` in web/.
2. After the five branches merge, run `xcodegen generate` and the unsigned xcodebuild, checking for new warnings.
3. Run the full SaturnCore suite under timeout (the tree differs from what any single builder tested), then SaturnUI, then `npm test` and `npm run build` in web/.
4. Run DaemonConnectionPendingTests 10 times in a row.
5. Diff the screenshots against the baseline.
6. Grep to confirm that none of the listed symbols, Workflow identifiers or V5 paths remain.
7. Run the new unused-export check in web/.
8. Check that web/src/protocol.ts commands still match the daemon's command list.
9. Exercise the daemon with a chat, a spec draft and a merge-queue entry through `npm run demo` or the daemon socket.
