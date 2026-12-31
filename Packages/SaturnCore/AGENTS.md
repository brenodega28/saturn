# SaturnCore and saturnd

The UI-free engine and the `saturnd` daemon: protocol, SSH, git, worktrees, the delivery pipeline, checks, Lavish, storage.

## Commands
- Build: `swift build --package-path Packages/SaturnCore`
- Test everything: `swift test --package-path Packages/SaturnCore`
- One suite: `swift test --package-path Packages/SaturnCore --filter RepoRatingFlowTests`

## Rules
- No SwiftUI or AppKit here. Keep it Swift 6 strict-concurrency clean.
- Agent tiers: `AgentKind` is `.general` (cross-project chat), `.commander` (a project's main chat) and `.pilot` (one task), plus crew kinds `.builder` and `.checker`. Old ids `lead`, `global-lead` and `global_lead` are read-time aliases only (`AgentKind(id:)`); never write them.
- Storage changes go through a new GRDB migration in `Storage/AppDatabase+Migrations.swift`; never edit a shipped one. Add the table to `AppDatabaseTests.migratesAllTables`.
- Protocol changes (commands in `Daemon/Commands.swift`, JSON stored in `ChatMessage.text`) stay backward compatible with older daemons and app builds where possible and are mirrored in `web/src/protocol.ts`. Call out every protocol change in your report.
- Commands the web client sends need a `chat.`, `run.` or `approval.` name, or an entry in `Remote/RemoteAccessPolicy.swift`.
- Add tests in `Packages/SaturnCore/Tests` for every new behavior. `InProcessAgentLauncher.swift` fakes the `claude` CLI: teach it a new trigger when a flow needs the model to call a Saturn tool. The shell script in `FakeClaude.swift` only covers the tests that need a real process.
- Tools for the General, Commander and Pilot live in `Handoff/` (schema, description, decode) and are granted in `AgentRunDriver.tools(for:)`; validate input in the driver and throw `HandoffError.notAllowed` with readable lines.
- Files under `Sources/SaturnCore/Resources` ship inside `SaturnCore_SaturnCore.bundle` next to saturnd, so they also reach remote daemons. Add new resource folders to `Package.swift`.
- When the change is user-visible, build and run the app and use the feature end to end.
- Short, well-named types and functions; comment only when really necessary.
