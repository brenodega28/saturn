# Agent instructions

Only what an agent can't work out from the code. Keep this under a page; enforce anything that matters with a check or a hook instead.

## Commands
- Add the exact commands to build, lint and test this project.

## Conventions

## Gotchas

## Stack

- **macOS app** (`Saturn/`): Swift 6 + SwiftUI for macOS 26, generated with XcodeGen from `project.yml` (`Saturn.xcodeproj` is git-ignored). Sparkle for updates, SwiftTerm for terminals.
- **SaturnCore** (`Packages/SaturnCore`): UI-free Swift engine that also builds `saturnd`, the daemon the app talks to. GRDB/SQLite, Yams, Hummingbird + WebSocket.
- **SaturnUI** (`Packages/SaturnUI`): shared SwiftUI components and theme.
- **Saturn Remote** (`web/`): mobile web client and PWA in React 18, TypeScript, Vite and Zustand, tested with Vitest and Testing Library.
- **Lavish** (`Packages/SaturnCore/Sources/SaturnCore/Resources/Lavish`): vendored, prebuilt spec editor bundled as a resource; not developed here.

Kind of app: a native macOS desktop app with a backend daemon and a small web client.

## Purpose

Saturn's own source: the native macOS ADE (agentic development environment), its `saturnd` daemon and its remote web client. Together they let a solo developer chat with a Lead that plans work and runs builder and checker agents in isolated git worktrees, on this Mac or over SSH, with deterministic checks, AI review pins and human approval before anything reaches `main`. Mission and specs live in `spec/`.

## Testing

Every change must include:

- **End-to-end tests of the user flow**: exercise the full flow the spec describes, across app, daemon and web client where they're involved.
- **Use the app**: build (`xcodegen generate`, then `xcodebuild -scheme Saturn build`), launch Saturn and use the changed feature.
- **Screenshots** of every UI change, attached as evidence: light and dark for the macOS app, phone width for `web/`.

Also add unit tests for new logic and keep the suites green: `swift test --package-path Packages/SaturnCore` and, in `web/`, `npm test`.
