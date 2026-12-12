---
title: Daemon version and Update daemon button on the machine page
status: in-progress
version: 1
workers:
  - {role: developer, name: Daemon Dev, reason: "Adds the engine version identity, protocol fields and installer plan, plus the Mac machine page fact, button, confirmation and updateDaemon", model: opus, model_reason: Protocol and daemon install/restart logic}
  - {role: developer, name: Web Dev, reason: Mirrors daemonVersion/daemonUpdateAvailable in protocol.ts and shows them on MachineScreen with tests, model: sonnet, model_reason: Small web client change against the frozen JSON shape}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the version comparison, the restart safety and the stopped-tasks warning", model: opus, model_reason: Daemon restart paths need a careful review}
  - {role: qa-tester, name: QA, reason: "Runs the suites, builds the app and screenshots the machine page and web screen", model: sonnet, model_reason: Targeted checks}
owner: ""
linked_runs: [156]
created: 2026-12-12
brief: "The machine page shows which saturnd version each machine runs and whether an update is available. It also gets an \"Update daemon\" button that first warns that any running tasks on that machine will be stopped while the daemon updates."
---

## Summary

Today the only daemon version is `SaturnProtocol.buildVersion`, hard-coded to "1.0.0". The SSH installer compares only that and the protocol version (`RemoteDaemonInstaller.plan`), so a rebuilt saturnd never counts as newer on a remote machine. The local daemon compares binary hashes instead (`DaemonBuild`, `LocalDaemon.runsOutdatedBuild`). Settings → Servers has a hidden "Upgrade Daemon" menu item for SSH only. This task gives each daemon a real, displayable version and adds updating to the machine page (Saturn/Views/MainWindow/Pages/MachinePageView.swift).
Engine: the daemon's version string is the app's marketing version plus the first 7 hex characters of its own binary's SHA-256 (`DaemonBuild`), for example "1.4.0 (a1b2c3d)". `saturnd version` prints it alongside `binaryHash`. `Welcome` and `MachineDetail` carry it as `daemonVersion`. `RemoteDaemonInstaller.plan` treats a different binary hash as `.upgrade`, while protocol-newer still means `.daemonIsNewer`. `MachineDetail` also gets `daemonUpdateAvailable: Bool`, computed by the client side (the app knows the bundled helper's hash). If computing it in the daemon is awkward, the Mac app computes it and the web shows only the version.
Mac app: the machine page shows a "Daemon" fact with the version and an "Update available" tag when it is outdated. It also gets an "Update daemon" button in the header or that fact row. Clicking it opens a confirmation: "Update the Saturn daemon on <machine>? N running tasks will be stopped while the daemon updates." The second sentence becomes "No tasks are running." when N is 0. On confirm, a local machine restarts onto the bundled helper (`LocalDaemon.restart`) and an SSH machine runs `upgradeServer` (`ensureInstalled(confirmedRestart: true)`), with a progress state and errors shown inline. The button works even when the machine is up to date, as a reinstall. Settings' existing Upgrade Daemon keeps working, through the same code path.
Saturn Remote: MachineScreen shows the daemon version, with Update available when known. There is no update button on the web, because updating needs this Mac to upload the binary.

## Interfaces

- `DaemonVersion` gains `binaryHash: String?`; `saturnd version` JSON = {protocolVersion, buildVersion, binaryHash}
- `SaturnProtocol.displayVersion(build: DaemonBuild?) -> String` = "<buildVersion> (<hash prefix 7>)"; `buildVersion` comes from the app's marketing version (injected at build or kept in one constant updated with releases)
- `Welcome.daemonVersion: String?` and `MachineDetail.daemonVersion: String` plus `MachineDetail.daemonUpdateAvailable: Bool?`. JSON keys `daemonVersion` and `daemonUpdateAvailable` are mirrored in web/src/protocol.ts
- `RemoteDaemonInstaller.plan`: same protocol and a different binaryHash means `.upgrade`
- Mac: `AppModel.updateDaemon(_ workspace: DaemonWorkspace) async` handles local and SSH; Settings' Upgrade Daemon calls it

## Out of scope

- An update button in Saturn Remote
- Auto-updating daemons without the user clicking
- Resuming stopped tasks automatically after the restart, beyond what the engine already does

## Acceptance criteria

- [ ] The Mac machine page for the local machine and for an SSH machine shows a Daemon fact with a version like '1.0.0 (a1b2c3d)'
- [ ] When the machine's daemon binary hash differs from this Mac's bundled saturnd, the fact shows 'Update available'
- [ ] Clicking 'Update daemon' shows a confirmation naming the machine and the number of running tasks that will be stopped, or 'No tasks are running.'
- [ ] Confirming on the local machine restarts the local daemon onto the bundled build and the page reconnects. Confirming on an SSH machine uploads and restarts saturnd there, and the version shown afterwards matches the bundled build
- [ ] A rebuilt saturnd with an unchanged buildVersion now counts as an upgrade for SSH machines (unit test on plan)
- [ ] Errors during update show inline on the machine page and leave the button usable
- [ ] Saturn Remote's machine screen shows the daemon version (and Update available when known); web tests and `npm run build` pass
- [ ] SaturnCore unit tests cover version parsing, display formatting and plan(); the unsigned Mac build succeeds; light/dark render-view screenshots of the machine page (up to date, update available, confirming) and phone-width web screenshots

## Verification

Run the filtered SaturnCore suites (RemoteDaemonInstaller, MachineDetail, protocol) under timeout. In web/, run `npm test`, `npm run build` and `npm run screenshots`. Do the unsigned Mac build and take render-view screenshots of MachinePageView fixtures for the up-to-date, update-available and confirmation states. Through the daemon, check that `saturnd version` prints the hash and that the welcome carries daemonVersion.
