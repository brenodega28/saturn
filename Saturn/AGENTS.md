# Saturn macOS app and SaturnUI

The native SwiftUI app in `Saturn/` (Swift 6, macOS 26) and the shared components and theme in `Packages/SaturnUI`. These rules cover both.

## Commands
- Generate the project: `xcodegen generate` (after adding or removing files; `project.yml` is the source of truth)
- Build (agents, unsigned): `xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO -derivedDataPath .build/DerivedData COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$HOME/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"`, after `scripts/warm-worktree.sh` in a new worktree
- Screenshots in light and dark: `scripts/render-view --view <TypeName> --out <dir>` (`--list` for fixtures; add one in `tools/render-view/Sources/Tool/Fixtures.swift`)
- App tests: `xcodebuild -scheme Saturn test`
- SaturnUI tests: `swift test --package-path Packages/SaturnUI`

## Rules
- The design canvas (https://claude.ai/artifact/2rBPXF4C8fJi8RvWDGB9BD) and `spec/DESIGN.md` define layout, copy and behavior. Match them; if you must differ, say so in your report.
- Keep logic out of views: anything that isn't rendering belongs in SaturnCore. The app only renders state from the engine and sends daemon commands through `DaemonWorkspace`.
- Use the SaturnUI theme tokens (`Tokens`, `Theme`) for every color so light and dark both work; no hard-coded colors except design accents.
- UI copy names the tiers General, Commander and Pilot, and calls the worker agents the crew.
- Never commit `Saturn.xcodeproj`; it is generated.
- Fix every build warning you introduce.
- View-model logic is tested in `SaturnTests` or `Packages/SaturnUI/Tests`, following the testing rules in the root AGENTS.md.
- For any UI change, run the app, use the changed feature, and attach screenshots in light and dark mode to your report.
- Short, well-named types and functions; comment only when really necessary.
