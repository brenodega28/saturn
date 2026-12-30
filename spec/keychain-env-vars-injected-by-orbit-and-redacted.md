---
title: Keychain env vars injected by Orbit and redacted for agents
status: in-progress
version: 1
workers:
  - {role: developer, name: Env Dev, reason: "Builds the store, injection, redaction and tools", model: opus, model_reason: Security-sensitive engine and protocol work}
  - {role: code-reviewer, name: Env Reviewer, reason: Hunts for any path where a value reaches an agent, model: opus, model_reason: Leak review needs a careful read}
owner: ""
linked_runs: [155]
created: 2026-12-30
brief: "Stores project variables in the Keychain, injects them into what Orbit runs and redacts them from everything agents see."
---

Part of the roadmap “Project environment variables kept from agents”.

## Summary

Build the ProjectEnvironment store (a Keychain item per project, access list Saturn.app plus saturnd, with a test double), the env.list, env.request and env.touch commands and the env.changed event, the list_env_vars and request_env_var tools, injection into app.start instances, the setup script and deterministic checks, and OutputRedactor on every agent-visible output path. Post a 'Needs a value' note in the Commander chat on request. Mirror the commands in web/src/protocol.ts (types only). Don't change Saturn/ views.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] Injection, redaction and no-value-over-socket tests pass.
- [ ] Agent processes never receive the variables (test).
- [ ] web npm test and npm run build pass, and the filtered SaturnCore suites pass under timeout.

## Verification
