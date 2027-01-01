# Saturn Remote (web/)

The mobile web client and PWA: React 18, TypeScript, Vite and Zustand. It talks to saturnd over WebSocket and reads a replica of the daemon's database.

## Commands
Run from `web/`:
- Install: `npm ci`
- Test: `npm test`
- Type-check and build: `npm run build`
- Screenshots at phone width: `npm run screenshots`
- Run against a fixture daemon: `npm run demo`

## Rules
- Write components as `function Name()`, never `const Name = () => {}`.
- `src/protocol.ts` must match the daemon's protocol in `Packages/SaturnCore/Sources/SaturnCore/Daemon`. If they disagree, say so instead of guessing.
- Copy names the tiers General, Commander and Pilot and calls the workers the crew, matching the macOS app.
- Vitest and Testing Library tests live in `web/test` and follow the testing rules in the root AGENTS.md. Run `npm test` and `npm run build` before committing.
- For UI changes, run `npm run screenshots` (or `npm run demo`) and attach screenshots at phone width.
- Short, well-named functions; comment only when really necessary.
