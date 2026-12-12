---
title: "Fix choppy typing, scrolling and clicks in the macOS app"
status: in-progress
version: 1
workers:
  - {role: developer, name: Data Layer Dev, reason: "Caches chat summaries, badges and main/archived chats per invalidation, coalesces DaemonConnection.revision, isolates draft keystrokes in ChatDraftStore, and adds loadRequestThread. Owns Saturn/DaemonWorkspace*.swift, Saturn/AppModel*.swift, SaturnCore Daemon/DaemonConnection.swift and Agents/ChatDraftStore.swift, plus their tests", model: opus, model_reason: Observation and concurrency changes in the engine and app model are subtle and easy to get wrong}
  - {role: developer, name: Views Dev, reason: "Removes the RequestChat polling and per-render arrays, adopts loadRequestThread, memoizes Markdown and code highlighting, and drops direct DB reads from view bodies. Owns Saturn/Views/** only", model: sonnet, model_reason: Well-scoped SwiftUI view changes against a frozen API}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks both branches against the criteria, especially that caches invalidate correctly (no stale badges or summaries) and that the coalescing never drops the last change", model: opus, model_reason: Cache invalidation and concurrency need careful review}
  - {role: qa-tester, name: QA, reason: "Merges both branches, runs the touched suites and the unsigned build, diffs render-view screenshots and runs the recompute stress check", skills: [qa-engineer], model: sonnet, model_reason: Runs the defined checks}
owner: ""
linked_runs: [108]
created: 2026-12-12
brief: "Stop the app from re-running SQLite queries and Markdown parsing on the main thread on every keystroke, scroll and daemon event. Derived sidebar and chat state is computed once per change and cached, and a few views stop over-invalidating."
---

## Summary

Reading the code (main @ b2060be) turned up several hot paths that explain the stutter.

(1) SwiftUI view bodies call DaemonWorkspace helpers that run synchronous GRDB queries on the main actor:
- `chatSummaries()` runs about 5 queries per project per call.
- `commanderBadge(in:)` loads every message of the Commander chat.
- `mainChat`, `archivedChats` and `lastUsed` also hit the database.

They run on each body evaluation of ChatSidebar, PageTabStrip, ProjectPage, CommandPalette and ChatSideBarProjectPane.

(2) `ChatSideBar` calls `workspace.summary(of:)`, which rebuilds every chat summary just to find one.

(3) Each of those reads observes `connection.revision`. `DaemonConnection.replicaChanged()` bumps it on every replica write, which is many times a second while agents stream, so the whole sidebar and tab strip recompute constantly.

(4) RequestChat polls `reload()` every second and also reloads on every revision. Each reload rebuilds the full thread from the database, and `.animation(value: items.map(\.id))` plus the FollowSignature arrays are rebuilt each render.

(5) Typing writes the draft on every keystroke into the @Observable ChatDraftStore. For a new chat that mutates `drafts`, which `draftSummaries()` (sidebar) observes, so each keystroke re-renders the sidebar and with it all the queries above.

(6) MarkdownText re-parses Markdown and re-highlights code on every body evaluation, including each time a LazyVStack row scrolls into view.

The fix:
- Cache derived state per revision, and coalesce revision bumps.
- Move thread loading off the main actor.
- Isolate keystrokes from observers other than the composer.
- Memoize Markdown parsing.

Split: one builder owns the data and observation layer (DaemonWorkspace/AppModel extensions, DaemonConnection and ChatDraftStore in SaturnCore). The other owns the views (Saturn/Views/**). The existing public method signatures stay the same, so the two branches can't conflict and each compiles alone.

## Interfaces

- Unchanged signatures, made cheap. `DaemonWorkspace.chatSummaries()`, `summary(of:)`, `mainChat(in:)`, `archivedChats(in:)`, `commanderBadge(in:)`, `lastUsed(_:)` and `AppModel.chatSummaries()` keep their signatures. They return from a per-workspace cache that is rebuilt at most once per invalidation, not once per call. `summary(of:)` becomes a dictionary lookup by chat id.
- New `DaemonConnection.revision` semantics: replica-change bumps are coalesced to at most one per ~100 ms (trailing edge, so the last change is never dropped). Bumps on reconnect stay immediate. `settleAll()` and the session agent refresh still run on every replica change.
- New SaturnCore type `ChatDraftStore`: keystroke updates to an existing draft's text no longer mutate state that `newDrafts()` observers track. Only create, delete, and changes of the draft's title or preview do. `chatDraft(chatID:)`, `newDraft(id:)`, `setChatDraft`, `updateNewDraft` and `flush()` keep their signatures.
- New method `DaemonWorkspace.loadRequestThread(for:in:) async -> RequestThreadData?`: the same result as `requestThread(for:in:)`, built off the main actor. The sync version stays for existing callers and tests. The views builder adopts the async version in RequestChat. The views builder stubs it as `await MainActor.run { requestThread(...) }` only if its branch must compile before the data branch lands. The data builder owns the real implementation in `Saturn/DaemonWorkspace+ChatOwner.swift`.
- New view-side cache `MarkdownParser.blocks(_:)`: memoized through a bounded LRU cache (≈500 entries, keyed by text) in the app target. Code highlighting is memoized the same way.

## Out of scope

- The web client (web/)
- Daemon-side (saturnd) performance and the agent pipeline
- Visual or behavior changes: everything must render byte-identically in render-view
- Rewriting the sidebar or chat into new architectures; this is targeted fixes only
- The Code and Changes tabs, unless a builder finds an equally clear main-thread DB or parse hotspot there (note it in the report rather than expanding scope)

## Acceptance criteria

- [ ] A test that renders or recomputes the sidebar inputs many times between two revisions runs the chat-summary database queries only once (for example, a query counter or an injected database spy).
- [ ] `summary(of:)` no longer calls `chatSummaries()` per call, and ChatSideBar costs O(1) per render.
- [ ] `commanderBadge(in:)` no longer loads the full message list on each call. It is derived from the cache, or from a COUNT/EXISTS query that runs once per invalidation.
- [ ] 100 replica changes inside 50 ms produce no more than 2 `revision` bumps, and the final state is always observed. Covered by a SaturnCore unit test.
- [ ] Typing into an existing new-chat draft does not invalidate `newDrafts()` observers. Covered by a SaturnCore observation test, using withObservationTracking on `newDrafts()` around `updateNewDraft` text edits.
- [ ] RequestChat has no 1-second polling loop, reloads on revision or chatRevision or taskActivity only, and builds the thread off the main actor through `loadRequestThread`.
- [ ] RequestChat no longer computes `items.map(\.id)` arrays for animation and follow on every body evaluation. It uses a cheap equatable key, such as count plus last id.
- [ ] `MarkdownParser.blocks` and code highlighting are memoized, and a unit test shows that a repeated call with the same text returns without re-parsing.
- [ ] No SwiftUI view body in Saturn/Views calls `try? database.` directly. Builders list any remaining main-thread DB reads that happen in response to user actions, with their reasons.
- [ ] render-view screenshots in light and dark are byte-identical before and after for the sidebar, chat, tab strip and project page.
- [ ] `swift test --package-path Packages/SaturnCore` (the relevant suites) passes, as do SaturnUI tests and the unsigned agent build.

## Verification

Each builder:
- runs its targeted suites under `timeout`;
- builds unsigned with `xcodegen generate` plus the agent build;
- compares render-view output before and after.

The data builder adds the query-count, coalescing and draft-observation tests. The views builder adds the Markdown memo test and confirms the polling loop is gone.

QA merges both branches, runs the touched suites and the build, and diffs the render-view screenshots. It also runs a scripted stress check: drive about 200 replica writes through a test daemon or fixture and assert the bounded recompute counts.

The user then confirms subjectively that typing, scrolling and clicks are smooth in their signed build.
