# Agent instructions

Only what an agent can't work out from the code. Keep this under a page; enforce anything that matters with a check or a hook instead.

## Commands
Run from the repo root unless noted:
- Engine and daemon tests: `swift test --package-path Packages/SaturnCore`
- Generate the Xcode project: `xcodegen generate`
- Build the app as an agent (unsigned, never the user's signed build): `xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO -derivedDataPath .build/DerivedData COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$HOME/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"`
- Build and open the user's signed dev build without the Xcode app (user only, never agents): `scripts/dev.sh`, extra arguments go to `xcodebuild` (`scripts/dev.sh -jobs 4`)
- In a new worktree, first clone the main checkout's package checkouts (seconds): `scripts/warm-worktree.sh`
- Screenshot a macOS view in light and dark without a display: `scripts/render-view --list`, then `scripts/render-view --view <TypeName> --out <dir>`; fixtures live in `tools/render-view/Sources/Tool/Fixtures.swift`
- SaturnUI tests: `swift test --package-path Packages/SaturnUI`
- Web client (in `web/`): `npm test`, `npm run build`, `npm run screenshots`

There is no separate linter; the Swift compiler's warnings and `tsc` in `npm run build` are the lint.

## Conventions
- Each area has its own AGENTS.md with its rules: `Packages/SaturnCore/AGENTS.md`, `Saturn/AGENTS.md` (also covers `Packages/SaturnUI`) and `web/AGENTS.md`. Read it before changing that area.
- Logic lives in SaturnCore; the app and the web client only render state and send daemon commands.
- Short, well-named types and functions; comment only when really necessary.

## Gotchas
- `Saturn.xcodeproj` is generated and git-ignored: run `xcodegen generate` after adding or removing files.
- A daemon protocol change must be mirrored in `web/src/protocol.ts`, and `web/` is often built by a different agent: state the exact command names and JSON shapes in your report.
- `swift test` for SaturnCore spawns fake `claude` processes and takes several minutes; filter to a suite while iterating and wrap every test command in `timeout`.
- Agent hosts have no display: don't launch the app or use `osascript`, `find /` or a broad `pkill -f`. Use `scripts/render-view` for macOS screenshots, never an ad-hoc package.

## Stack

- **macOS app** (`Saturn/`): Swift 6 + SwiftUI for macOS 26, generated with XcodeGen from `project.yml` (`Saturn.xcodeproj` is git-ignored). Sparkle for updates, SwiftTerm for terminals.
- **SaturnCore** (`Packages/SaturnCore`): UI-free Swift engine that also builds `saturnd`, the daemon the app talks to. GRDB/SQLite, Yams, Hummingbird + WebSocket.
- **SaturnUI** (`Packages/SaturnUI`): shared SwiftUI components and theme.
- **Saturn Remote** (`web/`): mobile web client and PWA in React 18, TypeScript, Vite and Zustand, tested with Vitest and Testing Library.
- **Lavish** (`Packages/SaturnCore/Sources/SaturnCore/Resources/Lavish`): vendored, prebuilt spec editor bundled as a resource; not developed here.

Kind of app: a native macOS desktop app with a backend daemon and a small web client.

## Purpose

Saturn's own source: the native macOS ADE (agentic development environment), its `saturnd` daemon and its remote web client. Together they let a solo developer chat with a General across all projects and a Commander per project, whose Pilots plan each task and run the crew (builder and checker agents) in isolated git worktrees, on this Mac or over SSH, with deterministic checks, AI review pins and human approval before anything reaches `main`. Mission and specs live in `spec/`.

## Testing

Every change must satisfy:

- **End-to-end tests of the user flow**: exercise the full flow the spec describes, across app, daemon and web client where they're involved.
- **Use the app**: build (`xcodegen generate`, then the unsigned agent build above) and use the changed feature; on a host without a display, exercise it through the daemon, `npm run demo` or `scripts/render-view` instead of launching Saturn.
- **Screenshots** of every UI change, attached as evidence: light and dark for the macOS app (`scripts/render-view`), phone width for `web/` (`npm run screenshots`).

Testing rules:

- Test each behaviour once, at the cheapest level that can catch it breaking; an existing or extended test counts. Extend or parameterize one before adding another, and skip trivial code (getters, constants, plain forwarding, wording).
- No real sleeps: wait on a condition or use a fake clock. Real processes and network only in end-to-end tests.
- While building, run only the affected tests. Edit a test when behaviour changes, without losing coverage.
- Reviewers pin redundant, trivial or slow tests and uncovered behaviour; a test edit is a defect only when it loses coverage.
- QA starts from the check results Saturn recorded, runs only what they don't cover and never reruns a suite that passed on the same code.

Keep the suites green: `swift test --package-path Packages/SaturnCore` and, in `web/`, `npm test`. QA runs only the suites for the areas the diff touches (map in `.claude/skills/qa-engineer/SKILL.md`), each under `timeout`, and the full SaturnCore suite only when its tree differs from what the builder tested (several branches merged, or main moved).
