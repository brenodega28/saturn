---
title: Mac Run card v6
status: in-progress
version: 1
workers:
  - {role: developer, name: Mac Dev, reason: "Builds the SwiftUI card, the snapshotter and the actions", model: sonnet, model_reason: UI work against a frozen engine contract}
  - {role: code-reviewer, name: Reviewer, reason: Checks the card against the design and the contract, model: sonnet, model_reason: UI diff review}
  - {role: qa-tester, name: Mac QA, reason: Renders every preset in light and dark and drives the actions end to end, model: sonnet, model_reason: Screenshot and flow checks}
owner: ""
linked_runs: [172]
created: 2026-12-30
brief: "Rebuild the chat's running-apps row as the Run card v6, with snapshots, states, actions and a folded view."
---

Part of the roadmap “Run card v6”.

## Summary

Replace RunningAppsRow in Saturn/Views/Chat with a RunCard view that follows project/V7RunCard.dc.html in the design artifact (read it with the Artifact tool, action read, on https://claude.ai/artifact/2rBPXF4C8fJi8RvWDGB9BD). The header has a 30pt status tile coloured by the worst state (crashed is stuck, running is done, starting is build, otherwise idle), a ring animation while anything runs, the title 'Running N apps' / 'Starting N apps' / 'An app crashed' / 'Nothing running', a subtitle that counts each state and ends '· on this Mac' (or the SSH host's name), 'Stop all' when more than one app is active, and a chevron that folds the card. Folded, the header shows a pill for each app. Each row has a 92x58 thumbnail, the name, a framework tag, the state label and dot, then the branch, uptime and memory. Next come the localhost URL pill (accent when running, dimmed while starting), Logs and Restart icon buttons, and Stop or Start. Under that sits a log strip with the newest line and its age, a progress bar while starting, and on a crash a red strip with an 'Ask Pilot to fix' button. The running thumbnail is a real snapshot of http://localhost:<port>, taken with an off-screen WKWebView about 3 seconds after the app is running and then every 60 seconds while the card is visible, and cached in memory per instance. Starting shows a shimmer, crashed shows '!', stopped shows a play glyph, and SSH projects get a neutral placeholder. Logs opens the existing app output view for that instance. 'Ask Pilot to fix' sends a chat message to this chat's Commander with the app name, the exit code and the last 20 log lines. Stopped and crashed apps stay on the card. Use Tokens from SaturnUI, and add any missing colour tokens there. Respect Reduce Motion. Add render-view fixtures for the five presets. This task owns Saturn/Views/Chat/RunningAppsRow.swift (replaced), new RunCard files, Saturn/DaemonWorkspace+AppRunner.swift, the call site in RequestChat.swift, Packages/SaturnUI tokens and tools/render-view fixtures.

## Interfaces

- Uses AppInstance.framework, memoryBytes and lastLog, and app.restart, exactly as frozen in engine-app-details
- DaemonWorkspace.restartInstance(named:in:) async calls app.restart
- RunCard(instances: [AppInstance], host: String?, actions: RunCardActions), where RunCardActions has start, stop, restart, stopAll, logs and askPilotToFix closures

## Out of scope

- The web client card
- Engine changes

## Acceptance criteria

- [ ] The card shows every instance (running, starting, crashed and stopped) with the state colours and labels from the design
- [ ] Stop, Start, Restart and Stop all call the right daemon commands, and the card updates from app.instances
- [ ] A running local app shows a real snapshot of its page within about 5 seconds, refreshed while visible
- [ ] 'Ask Pilot to fix' posts a message with the name, exit code and last log lines to the chat
- [ ] Folding shows the state pills and keeps the folded state while the chat is open
- [ ] render-view screenshots of the one, many, crashed, stopped and folded fixtures in light and dark are attached and match the artboards
- [ ] The unsigned app build succeeds and the SaturnUI tests pass

## Verification

Run scripts/warm-worktree.sh, xcodegen generate, the unsigned xcodebuild, and scripts/render-view --view RunCard in light and dark for every fixture. Also exercise start/stop/restart against Orbit through the daemon socket if possible.
