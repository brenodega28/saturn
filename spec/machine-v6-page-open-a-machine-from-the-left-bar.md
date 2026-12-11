---
title: "Machine v6 page: open a machine from the left bar"
status: in-progress
version: 1
workers:
  - {role: developer, name: Core and macOS Dev, reason: "Owns SaturnCore (history, diagnostics, fixes, protocol) and the macOS page; the app renders what the daemon serves, so they belong together", model: opus, model_reason: Engine and daemon protocol work plus a large SwiftUI page}
  - {role: developer, name: Web Dev, reason: "Owns web/ only, building the mobile Machine screen against the spec's exact JSON shapes with mocked data", model: sonnet, model_reason: Well-scoped UI work in one area against a fixed protocol}
  - {role: code-reviewer, name: Reviewer, reason: "Checks both branches against the spec, the protocol mirror and that diagnostics never change the machine", model: opus, model_reason: Cross-area review of a large diff with a protocol contract}
  - {role: qa-tester, name: QA, reason: Tests the merged work against a real daemon on both clients and attaches screenshots, skills: [qa-engineer], model: sonnet, model_reason: "Runs scripted daemon flows, suites and screenshots"}
owner: ""
linked_runs: [93]
created: 2026-12-11
brief: "Clicking a machine in the left bar opens its Machine page on macOS and mobile. The page shows the machine's details, an hour of CPU, memory, disk and network history, its projects and running Saturn agents, real diagnostics with fix buttons, and installed tools."
---

## Summary

This implements the "Machine v6" page from the design canvas (artboards V7Machine, V7Machine_Running and V7Machine_Laptop). Clicking a machine row in the left bar's machines list opens that machine's page, as a page tab on macOS and a full screen on mobile.

**Header:** the machine icon (laptop or server), name, a coloured status pill (Online, Online · RAM high, Offline) and facts:
- connection: This Mac, or SSH with its key;
- model with chip and RAM;
- macOS version;
- uptime;
- Saturn version on a local machine, or SSH latency on a remote one.

**Header buttons:**
- **Terminal** opens a terminal on that machine (macOS only).
- **More (…)** holds Disconnect and Remove machine, using the existing workspace and fleet actions. This Mac can't be removed.
- **Run diagnostics** turns into "Running diagnostics…" with a spinner, then "Run again".

**Left column:**
- **Resources:** four cards for CPU, Memory, Disk and Network. Each has its value, a 24-bar sparkline of the last hour and a subline, such as cores and load, "20.2 of 36 GB · Xcode 6.1 GB", free space, or interface and up/down speed. Values from 55% are amber and from 80% red, as the left bar meters already are.
- **Projects on this machine:** a table of Project (letter tile, name, path), Branch, Chats (status dots and text), Workers (crew faces and text), On disk and Open. A row opens that project's page. "Add a project here" opens the existing add-project flow aimed at this machine.
- **Running now:** Saturn's agents on this machine (Commander, Pilots, builders, checkers and the merge agent), with face, name · project, what it's doing, CPU, memory and how long it's run. It has no Stop button. When the list is empty it says "Nothing running on this machine right now."

**Right column:**
- **Diagnostics:** shows the last result ("Last run 2 days ago · all passed"). It runs 9 real checks in order, with a progress bar ("Checking memory headroom… 6 of 9"): connection, Claude CLI signed in, git identity, writable worktree folders, free disk space, memory headroom, ports for app previews (3000–3029), clock in sync, and Docker. Each check has a pass, warning or waiting state. A warning shows a note and a fix button: "Show top apps" lists the top memory users inline, and "Open Docker" starts Docker Desktop on that machine. The footer shows the duration and a Copy report button.
- **Installed tools:** Claude CLI, git, Node, Python, uv, pnpm and Docker, each with its version, or amber "not running"/"missing".

**Where the logic lives:** all logic is in SaturnCore. The daemon keeps one hour of health samples in a ring buffer (every 30 s, persisted so a daemon restart keeps them) and serves the page through new protocol commands. The apps only render it.

**Two builders, so they can't interfere:**
- **Builder 1** owns SaturnCore (sampler history, MachineDetail, diagnostics, fixes, commands) and the macOS app (Saturn/, SaturnUI, render-view fixtures).
- **Builder 2** owns web/ only.

Builder 2 builds against the exact JSON shapes below, using mocked data and demo fixtures, so it never waits on builder 1. QA then tests the merged work against the real daemon.

## Interfaces

- `machine.detail` {} → MachineDetail { name: string, kind: 'laptop'|'desktop'|'server', status: { level: 'green'|'amber'|'red'|'offline', text: string }, connection: { kind: 'local'|'ssh', text: string }, model: string, os: string, uptimeSeconds: number, saturnVersion: string, latencyMs?: number, health: HostHealth, network: { interface: string, inBytesPerSec: number, outBytesPerSec: number }, memoryTopApp?: { name: string, bytes: number }, history: { at: string, cpu: number, memory: number, disk: number, netBytesPerSec: number }[] (≤120 points, last hour), projects: { id: number, name: string, path: string, branch: string, chats: { stage: string }[], workers: { role: string }[], diskBytes: number }[], agents: { id: number, name: string, role: string, project: string, activity: string, cpuPercent: number, memoryBytes: number, startedAt: string }[], tools: { name: string, version?: string, state: 'ok'|'missing'|'notRunning' }[], diagnostics?: DiagnosticsReport }
- `machine.runDiagnostics` {} → DiagnosticsReport; progress is pushed as live event `machine.diagnostics` carrying DiagnosticsReport { state: 'running'|'done', startedAt: string, durationMs?: number, checks: { id: string, name: string, state: 'waiting'|'running'|'ok'|'warn'|'fail', result?: string, note?: string, fix?: { id: 'showTopApps'|'openDocker', title: string } }[] }
- `machine.fix` { fixID: 'showTopApps'|'openDocker' } → { topApps?: { name: string, bytes: number }[] }
- `machine.report` {} → { text: string } (plain-text report for Copy report)
- SaturnCore: HostHealthSampler keeps a persisted one-hour ring buffer; MachineDiagnostics runs the 9 checks without changing the machine (only the fix commands change anything)
- web/src/protocol.ts mirrors MACHINE_DETAIL, MACHINE_RUN_DIAGNOSTICS, MACHINE_DIAGNOSTICS (event), MACHINE_FIX, MACHINE_REPORT with these types
- macOS: new page `.machine(workspaceID)` in the page tab strip, opened by clicking a MachineStripRow; MachinePageView in Saturn/Views/V5/
- web: tapping a machine row opens a MachineScreen (web/src/screens/MachineScreen.tsx); Terminal hidden on web; More holds Remove for fleet machines (fleet.unregister) and nothing for the primary daemon

## Out of scope

- Stopping agents or processes from the page
- Non-Saturn processes in Running now
- Fixes beyond Show top apps and Open Docker
- History longer than one hour or charts beyond the sparklines
- A terminal in the web client

## Acceptance criteria

- [ ] Clicking a machine in the macOS left bar opens its Machine page as a page tab; the close button and tab close it; clicking it again focuses the existing tab
- [ ] Tapping a machine on mobile opens the Machine screen at phone width, with sections stacked in one column
- [ ] The header shows the real name, icon, status, connection, model, OS, uptime and Saturn version or SSH latency for this Mac and for an SSH machine
- [ ] Resources show live CPU, memory, disk and network values, coloured at 55% and 80%, with sparklines built from the daemon's last hour of samples; history survives a daemon restart
- [ ] Projects on this machine lists every project on that daemon with branch, active chats, working crew and size on disk; a row opens the project page, and Add a project here opens the add-project flow for that machine
- [ ] Running now lists the Saturn agents running on that machine with CPU, memory and running time, shows the empty message when none run, and has no Stop button
- [ ] Run diagnostics runs the 9 checks in order with live progress on both clients; a warning shows its note and fix; Show top apps lists the top memory users; Open Docker starts Docker Desktop; Copy report copies the plain-text report
- [ ] Diagnostics never change the machine; only the fix buttons do
- [ ] Installed tools show versions, with missing or not-running tools in amber
- [ ] Terminal opens a terminal on that machine (macOS); More offers Disconnect and Remove, and This Mac can't be removed
- [ ] An offline machine's page shows Offline with the last-known facts and disables Run diagnostics
- [ ] Unit tests cover the history ring buffer and its persistence, each diagnostic check (pass/warn), the fixes, MachineDetail building, and the web screen and protocol handling
- [ ] Screenshots: macOS light and dark for idle, running and done-with-warnings states via scripts/render-view; web at phone width for the same three

## Verification

Builder 1: run the targeted SaturnCore suites (sampler, diagnostics, machine detail, daemon commands) under timeout. Generate with `xcodegen generate`, build unsigned, and add render-view fixtures for the three states. Builder 2: `npm test`, `npm run build` and `npm run screenshots` in web/. QA on the merged branch: start a daemon and call machine.detail, machine.runDiagnostics (watching the machine.diagnostics events), machine.fix and machine.report. Run `npm run demo` against the daemon and open the Machine screen. Restart the daemon and check the history is kept. Attach render-view screenshots in light and dark, and web screenshots at phone width.
