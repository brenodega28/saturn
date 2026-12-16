---
title: Show SSH hosts without the username
status: in-progress
version: 1
workers:
  - {role: developer, name: Dev, reason: "Changes SSHDestination.displayName and the web host formatting, with tests and screenshots", model: sonnet, model_reason: "Small, well-scoped change across a few files"}
  - {role: code-reviewer, name: Reviewer, reason: Checks that every host label uses the new rule and that host matching still works, model: sonnet, model_reason: Small diff}
  - {role: qa-tester, name: QA, reason: "Runs the touched suites, the build and the screenshots", model: sonnet, model_reason: Scripted checks}
owner: ""
linked_runs: [162]
created: 2026-12-15
brief: "The project row subtitle, the Hosts section and every other place that shows an SSH host show \"macserver.local\" instead of \"bgomes@macserver.local\". The ssh:// prefix and the username are dropped. The .local stays."
---

## Summary

The sidebar project row shows "SSH · bgomes@macserver.local", while the Hosts section shows "macserver.local", so the same machine looks like two different ones. SSHDestination.displayName (Packages/SaturnCore/Sources/SaturnCore/Remote/SSHDestination.swift) only strips the ssh:// prefix. It should also drop any "user@" part and keep the host, any .local suffix, and a non-standard :port. Every Mac caller already goes through it: CommanderRow.location, FleetRecords, Records and ChatMessage. Saturn Remote formats hosts itself in web/src/format.ts (hostTitle), web/src/fleet.ts (sshSubtitle) and web/src/thread.ts. Add one `hostDisplayName(host)` helper there with the same rule and use it in all three. RemoteTaskReports matches a typed host against both the full destination and displayName, so "macserver.local" still finds the host. The stored destination (with the user) is unchanged and is still what ssh connects to.

## Interfaces

- SSHDestination.displayName(_:) -> String: removes "ssh://" and any leading "user@". "bgomes@macserver.local" → "macserver.local", "ssh://bgomes@macserver.local:2222" → "macserver.local:2222", "macserver" → "macserver"
- web/src/format.ts: export function hostDisplayName(host: string): string with the same rule, used by hostTitle, fleet.ts sshSubtitle and thread.ts

## Out of scope

- Changing the stored SSH destination or how ssh connects
- Renaming machines or the Hosts section itself

## Acceptance criteria

- [ ] A project on bgomes@macserver.local shows "SSH · macserver.local" in the Mac sidebar row, matching the Hosts section
- [ ] Saturn Remote shows "SSH · macserver.local" for the same project in its list, its fleet subtitle and its thread header
- [ ] A destination with a port keeps it (ssh://bgomes@host.local:2222 → host.local:2222), and a destination with no user is unchanged
- [ ] Unit tests cover displayName and hostDisplayName for user@host, ssh:// with a port, and a bare alias; `swift test --filter SSHDestination` and web `npm test` and `npm run build` pass
- [ ] A light/dark render-view screenshot of the project row and a phone-width web screenshot show the host without the username

## Verification

Filtered SaturnCore SSHDestination tests, web npm test and npm run build, the unsigned Mac build, render-view of the sidebar project row with a remote fixture, and npm run screenshots.
