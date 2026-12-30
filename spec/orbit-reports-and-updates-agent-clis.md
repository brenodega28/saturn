---
title: Orbit reports and updates agent CLIs
status: in-progress
version: 1
workers:
  - {role: developer, name: Orbit Dev, reason: "Builds the service, daemon commands, event and protocol.ts mirror", model: opus, model_reason: Daemon protocol and process work}
  - {role: code-reviewer, name: Orbit Reviewer, reason: "Checks the contract, the read-only check and the update process handling", model: opus, model_reason: Protocol and process review}
owner: ""
linked_runs: [158]
created: 2026-12-30
brief: Orbit detects the installed and latest versions of Claude Code and Antigravity and runs their update on request.
---

Part of the roadmap “Agents tab with CLI updates on the computer page”.

## Summary

Add an AgentCLIService in SaturnCore (Machine/ area) that, for providers signed in and used by Saturn, reads the installed version (reusing ToolLocator and MachineTools version parsing) and looks up the latest version read-only, without installing anything. Find a reliable read-only check for each CLI, for example the npm registry or Claude's native release manifest, and whatever source agy update uses. When no reliable check exists, report latestVersion nil and updateAvailable false, and document why. The update runs `claude update` or `agy update` with the located binary, a timeout and captured output, then rereads the version. Add the agentCLIs.* daemon commands and the agentCLIs event exactly as frozen. Mirror the types and command constants in web/src/protocol.ts. Each computer's daemon answers for itself, so SSH works through the existing remote daemon connection.

## Interfaces

- AgentCLI JSON: {provider: "claude"|"antigravity", name: String, installedVersion: String?, latestVersion: String?, updateAvailable: Bool, state: "idle"|"checking"|"updating"|"failed", error: String?, checkedAt: Date?}
- daemon command agentCLIs.list {} -> {agents: [AgentCLI]}: cached result, only signed-in providers Saturn uses, refreshed in the background when older than 6 hours
- daemon command agentCLIs.check {} -> {agents: [AgentCLI]}: forces a fresh version check
- daemon command agentCLIs.update {provider} -> {agent: AgentCLI}: runs that CLI's update, returns after it ends with the new installedVersion; fails with a readable error if the provider is unknown, not installed or already updating
- DaemonEvent.agentCLIs(agents: [AgentCLI]) with coding key "agentCLIs", sent on every state or version change

## Out of scope

- Any Saturn/ view change
- Web UI

## Acceptance criteria

- [ ] Only signed-in, used providers are listed
- [ ] Version comparison handles semver and the CLIs' real --version output
- [ ] update runs the CLI's own update with a timeout, emits updating then idle or failed, and returns the new version
- [ ] A second update while one is running is refused
- [ ] Tests use fake CLIs and a stubbed latest-version source; no test hits the network or installs anything
- [ ] web npm test and npm run build pass with the mirrored types

## Verification

Filtered SaturnCore suites under timeout, a real daemon client test of the three commands with fake CLIs, web npm test and npm run build.
