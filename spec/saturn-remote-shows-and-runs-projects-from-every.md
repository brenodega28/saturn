---
title: Saturn Remote shows and runs projects from every fleet machine
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: developer, name: Developer Fleet Relay, reason: "Adds the /ws/fleet/<id> route and relay in SaturnCore Remote, with close codes, revocation and tests", model: opus, model_reason: Daemon networking and protocol work}
  - {role: developer, name: Developer Web Fleet, reason: "Turns the web store into one session per machine, merges the sidebar, routes commands, adds offline states, tests and screenshots, and rebuilds the bundled dist", model: opus, model_reason: "Rework of the web store's session and replica architecture, not a UI tweak"}
  - {role: code-reviewer, name: Reviewer, reason: "Checks both branches against the frozen route and close codes, and auth on the relay", model: opus, model_reason: Security-sensitive relay and cross-area contract}
  - {role: qa-tester, name: QA, reason: "Two-daemon end-to-end run through the relay, targeted suites, web screenshots", model: opus, model_reason: A multi-daemon setup that is hard to reproduce}
owner: ""
linked_runs: [104]
created: 2026-12-11
brief: "The web client lists projects and chats from every machine its daemon is linked to, labelled with the machine name, not just the machine it's connected to. You can do everything there: open chats, send messages, answer questions, approve specs and merges. It works even when the Mac app is closed."
---

## Summary

Saturn Remote opens one WebSocket (`/ws`) to the daemon that serves it. `RemoteAccessGateway.serve` bridges that socket to the daemon's own line channel, so the web client only ever sees that one machine's replica. That daemon already has a fleet: SSH links to other machines' daemons (`FleetBridge`, hosts in `fleetHost`, listed by `fleet.list`), which keep running without the Mac app. The fix makes the serving daemon relay a browser session to any fleet host. A new WebSocket route `/ws/fleet/<daemonID>` authenticates the paired-device token exactly like `/ws`. It then opens that host's daemon transport (`RemoteDaemonInstaller.transport(destination:)`, i.e. `ssh <host> saturnd attach`, injectable through `SaturnHost.fleetTransport` for tests) and pipes newline-delimited protocol messages both ways, unchanged. To the remote daemon, the browser is an ordinary client: hello, welcome, replica sync, commands and events work as they do for the Mac app. So every action (messages, answers, spec approval, approve and merge, merge queue) works with no per-command relaying. On the web, the store goes from one session to one session per machine: the serving daemon plus each fleet host from `fleet.list` that has a daemon id. Each session has its own Connection, Replica, LiveState and activity cache. The sidebar merges projects from all sessions, labelled with the machine name as the Mac sidebar does. Every chat, command, notification and plan alert is routed to the session of the machine that owns it. It's split into two builders, with the WebSocket route and its message format frozen below. The engine builder owns `Packages/SaturnCore/Sources/SaturnCore/Remote/` (RemoteAccessServer.swift, a new FleetRelay.swift) and its tests. The web builder owns `web/` and the rebuilt bundle in `Packages/SaturnCore/Sources/SaturnCore/Resources/Remote/dist`. They share no files.

## Interfaces

- New WebSocket route on the Remote Access server: `GET /ws/fleet/<daemonID>?token=<deviceToken>` (daemonID = lowercase UUID from fleet.list). Auth identical to `/ws`; bad or revoked token closes with 4401 "Unauthorized", exactly like /ws
- Relay behaviour: the serving daemon looks up the fleet host whose daemonId matches, opens a NEW transport via `SaturnHost.fleetTransport ?? RemoteDaemonInstaller.transport(destination:)` (one per browser socket), and pipes text frames ↔ newline-delimited lines verbatim (same newline sanitising as /ws). The browser then speaks the normal protocol (hello → welcome → replica sync → commands/events) with the remote daemon
- Relay close codes: unknown daemonID → close 4404 "Unknown machine"; transport fails to start or exits → close 4502 "<host> is unreachable"; revoking the device closes every relayed socket of that device with 4401
- Discovery (unchanged command): `fleet.list` → `[FleetHostStatus { destination, name?, daemon?, state: connected|connecting|disconnected, error? }]`; the web opens a session for each entry with a `daemon` id that differs from the serving daemon's id
- Web: `socketURL` gains an optional daemonID → `/ws/fleet/<id>`; store holds `sessions: Record<daemonID, { connection, replica, commands, live, activity, name, status }>`; the serving daemon's session stays primary (pairing, machine screen); every record carries its daemonID; commands are sent on the owning chat's session
- Web UI: projects from every session in one sidebar, each subtitled with its machine name (as the Mac sidebar does); a machine that's offline shows its projects greyed out with "<name> offline" and actions disabled; MachinesStrip lists each session's machine
- No change to the daemon command set or JSON shapes beyond the new route; protocol.ts gets only the new close codes

## Out of scope

- Relaying through the Mac app (the ChatRelay / SetPeers path); fleet links on the serving daemon are the only source
- Adding or removing fleet hosts from the web (fleet.register is unchanged)
- Pairing the browser directly with remote daemons
- Multi-hop fleets (a fleet host's own fleet)
- Changes to the Mac app sidebar

## Acceptance criteria

- [ ] With the Mac app closed, Saturn Remote on the serving daemon lists projects from itself and from every connected fleet host, each labelled with its machine name
- [ ] Opening a chat on a fleet machine shows its full thread and live activity, updating live
- [ ] From the web, on a fleet machine's project: sending a message, answering a question, approving a spec and approving a merge all take effect on that machine's daemon
- [ ] Needs-you badges, notifications and plan-limit alerts include fleet machines and are labelled with the machine name
- [ ] An invalid or revoked token on /ws/fleet/<id> closes with 4401; an unknown id with 4404; an unreachable host with 4502, and the web shows that machine as offline and keeps the others working
- [ ] When a fleet host drops and comes back, the web session reconnects on its own without a reload
- [ ] The engine tests cover auth, routing by daemon id, verbatim piping (hello/welcome/command round trip through a fake transport), the close codes and revocation
- [ ] Web tests cover multi-session merging in the sidebar, command routing to the owning session, and offline-machine rendering; `npm test` and `npm run build` pass and the bundled dist is rebuilt
- [ ] Targeted SaturnCore suites (RemoteAccess*, Fleet*, DaemonTests) pass under timeout; unsigned app build succeeds
- [ ] Screenshots at phone width: the sidebar with projects from two machines, and a chat on the fleet machine

## Verification

Engine: run the RemoteAccess and Fleet suites. They use a fake `fleetTransport` that serves a second in-process SaturnHost, and check a full hello → welcome → `chat.send` round trip through `/ws/fleet/<id>`, plus each close code. End to end on this host: run two test daemons (A serving Remote Access, B registered in A's fleet through a local transport), pair a device on A, then use `npm run demo` or a Node WebSocket script to connect to `/ws/fleet/<B id>`. Confirm a project on B is listed and that a message sent through the relay lands in B's database. Web: `npm test`, `npm run build` and `npm run screenshots` with a two-machine fixture. QA also runs the real setup if it's reachable: the daemon on this Mac with macserver in its fleet.
