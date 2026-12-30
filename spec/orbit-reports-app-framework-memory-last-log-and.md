---
title: "Orbit reports app framework, memory, last log and restarts apps"
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Engine fields, sampling, restart command and the protocol mirror", model: opus, model_reason: Daemon protocol and process work}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the contract, throttling and process sampling", model: sonnet, model_reason: Focused diff against a frozen contract}
owner: ""
linked_runs: [170]
created: 2026-12-30
brief: "Orbit adds each app's framework, memory use and newest output line to its app instances, keeps stopped and crashed apps listed, and gains app.restart."
---

Part of the roadmap “Run card v6”.

## Summary

In AppInstanceManager and the app runner (Packages/SaturnCore), detect the framework from the command and the files in its directory: vite, next, django/manage.py, rails, storybook, flask, swift run, and so on. Store it as a short display name such as 'Vite' or 'Django', or nil. Sample the resident memory of the instance's process group about every 5 seconds while it runs, as memoryBytes. Keep the newest non-empty output line as lastLog. Publish app.instances when any of these change, throttled to at most one event per second per project. Make sure stopped and failed instances stay listed until they are started again or the project closes. Add AppCommands.Restart (app.restart) with a host handler. Mirror the new fields and APP_RESTART in web/src/protocol.ts and its tests. This task owns Packages/SaturnCore and web/src/protocol.ts.

## Interfaces

- AppInstance gains framework: String?, memoryBytes: Int64?, lastLog: AppLogLine?, all optional so older clients decode them
- app.restart {projectID: Int64, name: String} -> AppInstance; unknown name -> error 'No app named <name>'
- app.instances publishes at most once per second per project for memory and log updates; state changes publish at once
- Stopped and failed instances stay in app.list until restarted or the project closes
- web/src/protocol.ts: AppInstance gets framework?: string | null, memoryBytes?: number | null, lastLog?: AppLogLine | null; export const APP_RESTART = 'app.restart'; the response map gets 'app.restart': AppInstance

## Out of scope

- Any Mac app UI

## Acceptance criteria

- [ ] Unit tests cover framework detection for at least Vite, Next, Django, Rails, Storybook and an unknown command returning nil
- [ ] A running fake app reports memoryBytes > 0 and a lastLog equal to its newest line
- [ ] app.restart on a running app returns it starting again with the same command and port; on a stopped app it starts it
- [ ] Stopped and failed instances remain in app.list
- [ ] The SaturnCore app-instance suites pass, and web npm test and npm run build pass

## Verification

timeout swift test --package-path Packages/SaturnCore --filter the AppInstance and AppCommands suites; cd web && npm test && npm run build. The report states the exact JSON shapes.
