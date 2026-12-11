---
title: "Machine health: red only when the machine is about to stop working"
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: developer, name: Developer 1, reason: "Sonnet: threshold changes in one function, a summary string and fixtures", model: sonnet}
  - {role: code-reviewer, name: Code Reviewer, reason: "Sonnet: checks the thresholds against the spec", model: sonnet}
owner: ""
linked_runs: [86]
created: 2026-12-11
---

## Summary

Red should mean "critical, this machine is about to stop working", but today it also fires for conditions macOS recovers from by itself. The user's laptop shows red at 13% CPU, most likely a memory-pressure *warning*. The server shows amber at 77% CPU because of load the row doesn't display.

**New levels**, in `HostHealth.status`:
- **Red** only when the machine is about to stop working:
  - memory pressure is **critical**;
  - the disk is 95% used or more, or has less than 10 GB free;
  - the daemon is offline.
- **Amber** for strain:
  - memory pressure at warning;
  - the disk 85% used or more;
  - load at or above the core count, including sustained load above twice the cores, which is no longer red.
- **Green** otherwise.

**Visible reason.** The row's summary gains the load and a pressure marker, so the reason for amber or red is visible without hovering:
- `CPU 77% · Load 14/10 · RAM 21% · Disk 54%`
- RAM reads `RAM 60% (pressure)` when pressure is warning or critical.

The tooltip keeps listing each problem in plain words. The same rules apply in Saturn Remote's Machines row.

## Interfaces

- `HostHealth.status(sample:history:now:)`: red = memoryPressure critical, disk ≥ 95% or diskFreeBytes < 10 GB, or offline; amber = memoryPressure warn, disk ≥ 85%, load1 ≥ cores (sustained > 2× cores stays amber, with 'for N min' in the problem text); green otherwise
- `HostHealth.summary`: 'CPU x% · Load l/c · RAM y%[ (pressure)] · Disk z%'. The web `machineRow` summary uses the same text, built from the same fields

## Out of scope

- Notifications or pausing agents on red
- Configurable thresholds
- The tooltip change (task 154)

## Acceptance criteria

- [ ] Unit tests: memory warn → amber, memory critical → red, disk 90% → amber, disk 95% or < 10 GB free → red, load ≥ cores → amber, load > 2× cores for 6 min → amber (not red), offline → red, all normal → green
- [ ] The row summary shows load as 'Load 14/10' and marks RAM '(pressure)' when pressure is warn or critical, on macOS and in Saturn Remote
- [ ] Light and dark render-view screenshots of MachinesSection with green, amber (load, pressure warn) and red (pressure critical, disk 96%, offline) fixtures, plus a phone-width web screenshot, are attached
- [ ] HostHealth suites under timeout, web npm test and npm run build, and the unsigned xcodebuild pass

## Verification

1. Run the HostHealth unit tests under timeout.
2. Render the MachinesSection fixtures in light and dark.
3. Check this Mac's live row against `sysctl -n vm.loadavg hw.ncpu kern.memorystatus_vm_pressure_level` and `df -h`.
4. Take the web screenshot in `npm run demo` at phone width.
