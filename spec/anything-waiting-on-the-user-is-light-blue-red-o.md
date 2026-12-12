---
title: Anything waiting on the user is light blue; red only for critical and errors
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac App Dev, reason: "Repoints the need palette in SaturnUI, retints the gate/budget/loop-limit cards and moves warning uses to caution in Saturn/Views.", model: sonnet, model_reason: Small color and token change across a handful of view files.}
  - {role: developer, name: Web Dev, reason: Mirrors the palette in web/src/styles.css and the components that use --need for warnings., model: sonnet, model_reason: CSS variable change plus screenshots.}
  - {role: qa-tester, name: QA, reason: Checks colors in light and dark on both clients and that failures stay red., skills: [qa-engineer], model: sonnet, model_reason: Screenshot-driven check of a small diff.}
owner: ""
linked_runs: [114]
created: 2026-12-12
brief: "Gate decisions, budget and loop-limit holds, \"Needs you\" badges, toggles and tiles, and every other \"your input is needed\" state switch from pink/red to the light blue already used by question and merge-approval cards. Red stays only for failures, errors and critical machine health, in the macOS app and Saturn Remote."
---

## Summary

Tasks 157 and 173 moved merge approval and question cards to light blue (`Tokens.ready`). The rest of the "needs you" family still uses `Tokens.need`, which is pink-red (light 0xE7005F, dark 0xFF7EB3) and reads as an error. That covers:
- the "Needs you" toggle, badges, tiles and stage glyphs;
- permission cards and change requests;
- the waiting-on-you hold cards;
- `ChatRequestCard.tint`, which puts `.gate`, `.budget` and `.loopLimit` in `Theme.danger`.

This change makes light blue the single color for user input, so red keeps one meaning: something failed or is critical.

Approach: repoint the `need` palette (`Tokens.need`, `needBackground`, `needLine`, and `Theme.warning`, which aliases it) to the light-blue values of `ready`. Move gate, budget and loop-limit request cards from danger to need. Uses of `need` that are warnings rather than user input move to `caution` (amber):
- host capability "Missing";
- log "Warning" rows;
- the "warm" machine and plan meters.

Saturn Remote mirrors this in `web/src/styles.css`: `--need`, `--needBg` and `--needLine` get the light-blue values in dark and light, and the warning uses move to caution. The macOS app/SaturnUI and web/ are disjoint files, so two builders work in parallel.

## Interfaces

- SaturnUI Tokens: `need`, `needBackground` and `needLine` get the same light and dark values as `ready`, `readyBackground` and `readyLine` (light 0x2F6FB0, dark 0xE3F1FF; same alphas). `Theme.warning` follows, since it aliases `need`. `stuck`/`danger` are unchanged.
- Saturn/Views/Chat/ChatRequestCard.swift `RequestKind.tint`: `.question, .approval, .permission, .gate, .budget, .loopLimit` → `Theme.warning` (light blue); `.failure` stays `Theme.danger`. The gate, budget and loop-limit card backgrounds and lines follow the same palette.
- Warning-only uses of `need` move to `Tokens.caution`: HostCapabilitiesSection "Missing", the ChatLogEntry "Warning" tone, the MachinesStrip `.warm` meter and ReviewCards' passed-with-notes. Each builder lists any other `need` use it reclassifies.
- web/src/styles.css: `--need`, `--needBg` and `--needLine` take the light-blue `--ready` values in both the dark block and the `prefers-color-scheme: light` block. `.meter .fill.warm` and warning-only pills use `--caution`. `--stuck` is unchanged. No protocol changes.

## Out of scope

- Failure, error and critical states (task failed, run failed, tool errors, red machine health, diff deletions): they stay red.
- Renaming tokens (`need` keeps its name).
- Daemon or protocol changes.
- Lavish's own spec page styling.

## Acceptance criteria

- [ ] A gate needs-decision card, a budget hold and a loop-limit hold render light blue (icon, title and background) in light and dark. A failure card still renders red.
- [ ] The sidebar "Needs you" toggle, the CommanderRow "Needs you" badge, the needs-you stage glyph, the project pane "Needs you" tile, the subtask "your call" and worker "waiting on you" states, and permission cards are all light blue.
- [ ] Nothing that asks for user input renders in `Tokens.stuck`/`Theme.danger` anywhere in Saturn/Views (shown by a grep in the report).
- [ ] Host capability "Missing", log warnings and warm meters render amber (caution), not blue or red.
- [ ] Saturn Remote: needs-you badges, the needs toggle, the waiting banner and stage glyphs are light blue at phone width in dark and light. Failures stay red. `npm test` and `npm run build` pass.
- [ ] render-view screenshots, light and dark, of ChatSidebar, the request cards (gate, budget, failure) and QuestionCard for comparison. `npm run screenshots` at phone width for web.
- [ ] The unsigned agent build succeeds and SaturnUI tests pass.

## Verification

Steps:
1. Run `xcodegen generate` and the unsigned build.
2. Run `swift test --package-path Packages/SaturnUI` under timeout.
3. Run `scripts/render-view` for ChatSidebar and the request/hold card fixtures, light and dark (add a gate-card fixture if none exists), and compare against the merge-approval and question cards for color parity.
4. In web/, run `npm test`, `npm run build` and `npm run screenshots`.
5. Grep for `Tokens.danger`, `Theme.danger` and `Tokens.stuck` in Saturn/Views and confirm each remaining use is a failure, error or critical state.
