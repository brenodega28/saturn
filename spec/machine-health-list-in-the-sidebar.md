---
title: Machine health list in the sidebar
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: developer, name: Developer 1, reason: "One builder: the sampler, LiveState field, app sidebar section and web drawer share one protocol change. It's mostly small system calls plus UI, so Sonnet suffices", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the thresholds and the sampling code against the spec, model: sonnet}
  - {role: qa-tester, name: QA Tester, reason: "Compares the numbers against df, sysctl and memory_pressure on this Mac and takes the screenshots", model: sonnet}
owner: ""
linked_runs: [79]
created: 2026-12-10
---

## Summary

The top of the sidebar, above the Lead rows (the Global Lead and each project's pinned Lead), gets a "Machines" list.

**Rows.** Each connected Mac gets one row: this Mac, plus every remote or SSH daemon the app is connected to. A row shows the Mac's name, compact `CPU 34% · RAM 71% · Disk 66%`, and a status light.

**Status light.**
- **Red** when any of these is true: disk ≥ 90% used; macOS memory pressure at warn or critical; CPU load average above 2× the core count for 5 minutes; or the daemon is offline.
- **Amber** at disk ≥ 80%, or load ≥ 1× the core count.
- **Green** otherwise.

**Hover.** Hovering a row lists each problem in plain words, for example "Disk 92% used (34 GB free)", "Load 31 on 10 cores for 6 min", "Memory pressure: critical" or "Offline since 21:13".

**How it works.** Each daemon samples its own host every 10 s: CPU from host_statistics, the load average, memory pressure from the kernel's memory-pressure level, and disk from the volume that holds the Saturn data folder and project worktrees. It publishes the sample in LiveState. The rules that turn a sample into a status live in SaturnCore, so the app and the web client show the same result.

**Saturn Remote.** The drawer gets the same list. A phone only reaches the daemon serving it, so it shows that Mac.

## Interfaces

- SaturnCore `HostHealthSampler`: samples cpuPercent (host_statistics CPU ticks delta), load1/load5, cores, memoryUsedPercent plus memoryPressure (normal/warn/critical, via the kern.memorystatus_vm_pressure_level sysctl or a DispatchSource memory-pressure source), and diskUsedPercent plus diskFreeBytes for the volume of the Saturn data directory. It runs every 10 s on the daemon
- SaturnCore `HostHealth.status(sample, history, now) -> (level: green|amber|red, problems: [String])`: a pure function implementing the thresholds above, with the 5-minute load window held in a small ring buffer
- LiveState.hostHealth: {cpuPercent, load1, load5, cores, memoryPercent, memoryPressure, diskPercent, diskFreeBytes, level, problems: [String], sampledAt}, mirrored in web/src/protocol.ts with the exact JSON in the report
- App: `MachinesSection` at the top of the sidebar (above GlobalLeadRow/PinnedLeadRow), one `MachineHealthRow` per AppModel.orderedWorkspaces entry; offline workspaces show red with 'Offline since <time>' using the connection's last-seen time
- Web: a Machines section at the top of ChatsDrawer for the serving daemon

## Out of scope

- Configurable thresholds
- Notifications or system alerts when a Mac turns red
- History charts
- Pausing agents automatically when a Mac is unhealthy (a later 'run reliability' change can use this data)
- SSH-only projects with no daemon on the host

## Acceptance criteria

- [ ] The sidebar shows a Machines list above the Lead rows with one row per connected daemon, including this Mac, each with its name, CPU · RAM · Disk percentages and a status light
- [ ] HostHealth.status returns red for disk ≥ 90%, memory pressure warn or critical, load > 2× cores held for 5 min, or offline; amber for disk ≥ 80% or load ≥ 1× cores; and green otherwise. Unit tests cover each threshold and the 5-minute window (a short spike stays amber, not red)
- [ ] Hovering a row shows each problem in plain words with numbers (e.g. 'Disk 92% used (34 GB free)'); a green row's hover says 'Healthy'
- [ ] A disconnected daemon's row turns red within 30 s with 'Offline since <time>' on hover
- [ ] The sampler's numbers on this Mac match `df -h` for the data volume, `sysctl -n vm.loadavg` and `memory_pressure` to within a few percent (QA records the comparison)
- [ ] Saturn Remote's drawer shows the same row for its daemon at phone width
- [ ] Touched SaturnCore suites (under timeout), SaturnUI tests, web npm test and npm run build pass, and the unsigned xcodebuild succeeds
- [ ] Light and dark render-view screenshots of the Machines section with green, amber, red and offline fixture rows, plus a phone-width web screenshot, are attached

## Verification

On this Mac (currently load average about 27 on its cores):
1. Run the dev daemon and compare LiveState.hostHealth with `df -h`, `sysctl -n vm.loadavg hw.ncpu` and `memory_pressure`.
2. Check that the light's level matches the thresholds.
3. Stop a second test daemon and check that its row turns red with "Offline since".
4. Render MachinesSection fixtures in light and dark with scripts/render-view.
5. Open the web drawer in `npm run demo` at phone width.
6. Run the HostHealth unit tests and the touched suites under timeout.
