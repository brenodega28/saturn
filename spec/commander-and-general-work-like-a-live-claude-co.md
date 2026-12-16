---
title: Commander and General work like a live Claude Code session
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "Builds the live-session lifecycle, launch tools, queue exemption, prompts and FakeClaude mode, all in SaturnCore", model: opus, model_reason: Process lifecycle engine change with many edge cases}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the lifecycle edge cases and that crew agents keep today's behaviour", model: opus, model_reason: Concurrency and process-lifecycle review needs care}
  - {role: qa-tester, name: QA, reason: Runs the targeted suites and the real-daemon background-task wake-up check, skills: [qa-engineer], model: sonnet, model_reason: Follows a clear checklist}
owner: ""
linked_runs: [167]
created: 2026-12-15
brief: "The Commander and General keep one Claude Code process alive across turns, so background tasks keep running and wake them when they finish. Messages reach them mid-turn, they get Claude Code's full tool set, and they never wait behind the crew's concurrency limit. Their only extra is drafting specs and handing work to Pilots."
---

## Summary

Today the Commander and General behave like one-shot agents, not like a Claude Code session. That's why they get stuck: a Commander that says it will wait for a process and then act never wakes up. There are four causes. (1) Each turn runs a new `claude -p` process. On the `result` event, `AgentSession` closes stdin and `killIfLingering` SIGKILLs the process and its children after `lingerGrace` (10 s). Every `run_in_background` command dies, and a finished background task can never start a new turn. (2) `ClaudeLaunch.tools` passes `--tools` limited to Bash, Skill, Read, Glob, Grep, the edit tools and opt-in web/artifact tools. That leaves out subagents (Agent/Task), TodoWrite, BashOutput/KillShell, Monitor and the rest of Claude Code's default set. (3) They count against the project's `maxConcurrentAgents` (`AgentRuntime.shouldQueue`), so they sit in `.waiting` while a task's crew runs. (4) A message sent while they work goes into `queuedTurns` and waits for the turn to end. This change gives `AgentKind.commander` and `.general` on the Claude provider a persistent session. One Claude Code process (stream-json input) stays alive across turns. User messages, including those sent mid-turn, are written straight to its stdin. Stdin is not closed after a result, and there is no linger kill. When Claude Code starts a turn on its own (a background task finished, a Monitor event, a task notification), the session goes back to `.working`, and the transcript, replies, cost and usage are recorded as for any turn (`addTurnCost(continuingProcess:)` already handles a continuing process). The session is `.idle` between results while the process stays alive. Stop/interrupt, restart, a model, provider or permission-mode change, provider failover, context rollover and daemon shutdown still end the process; the next message relaunches with `--resume`. A crash in a persistent process uses the existing crash-restart path. They also launch without the `--tools` restriction, so Claude Code's full default tool set is available, plus Saturn's MCP tools and the opt-in web/artifact tools. Settings stay `--setting-sources project`, as the user chose. They are exempt from the per-project concurrency limit, so they never queue, and they don't count toward `runningCount` for crew agents. Their prompts are reworded. They are a normal Claude Code assistant that does the work itself. The one extra is that they may draft a spec and hand work to a Pilot when it can run in the background or is large enough to keep the user waiting. That is their judgement, not a rule. Pilots, builders, checkers and the merge agent keep today's per-turn lifecycle, tool list, linger kill and queueing. One developer owns the whole change because it is a single area: Packages/SaturnCore (AgentSession, AgentRuntime, ClaudeLaunch, RoleDefinition / AgentRuntime+Guides, FakeClaude). No daemon protocol or UI change is needed.

## Interfaces

- `AgentKind.keepsLiveSession: Bool` (true for .commander and .general): the single switch every rule below reads
- AgentSession, for live-session kinds on the Claude provider: `.turnCompleted` doesn't call `closeInput()` or `killIfLingering`. `send(_:)` while the process runs writes `ClaudeEvent.userLine` to stdin at once (no `queuedTurns`), and while idle with a live handle it writes to the same process instead of launching. Assistant or tool events arriving while idle set status to `.working` (a self-started turn), and the next `.turnCompleted` sets `.idle` and calls `runtime.turnEnded`
- Process end for live sessions: a clean exit after a result is an idle end. Stop, interrupt, restart, a model, provider or permission-mode change, failover and context rollover kill the live process, and the next turn relaunches with `--resume <sessionId>`
- `ClaudeLaunch.tools` / `arguments`: for live-session kinds, `--tools` is omitted so Claude Code's default tool set applies. `--setting-sources project`, hooks, MCP config and `--allowedTools` stay as today
- `AgentRuntime.shouldQueue` returns false for live-session kinds, and `runningCount(inProject:)` leaves them out
- Commander and General prompts (RoleDefinition, AgentRuntime+Guides, `ClaudeLaunch.delegateRule`): do the work yourself like Claude Code; draft a spec or create a task for a Pilot when the work can run in the background or would keep the user waiting. No 'never edit' or 'prefer handing' wording
- FakeClaude: a `persistent` mode that stays alive after each `result`, answers further stdin lines with further results, and can emit an unprompted turn (simulating a finished background task) after a delay
- No daemon protocol, web or app change

## Out of scope

- Loading user-level Claude Code settings, user MCP servers or plugins (project settings only)
- A persistent process for Antigravity. Antigravity Commanders and Generals get only the never-queue rule and the prompt change
- Changing the lifecycle, tools, queueing or permissions of Pilots, builders, checkers or the merge agent
- UI for listing or stopping a Commander's background tasks
- Permission profile changes

## Acceptance criteria

- [ ] With FakeClaude in persistent mode, a Commander session stays alive after its turn's `result`: there is no linger kill or 'still running background tasks' notice, status is `.idle`, and the same process id handles the next message
- [ ] A message sent to a working Commander is written to the live process at once and isn't held in `queuedTurns`
- [ ] An unprompted turn from the live process (a simulated finished background task) sets the Commander to `.working`, records its reply in the chat and its cost and usage, and returns it to `.idle`
- [ ] Stop, restart and a model change end the live process. The next message relaunches with `--resume` and the same session id. A crash uses the existing crash-restart path
- [ ] A Commander or General launch has no `--tools` argument and keeps `--setting-sources project`. Builder, checker, Pilot and merge-agent launches keep their exact `--tools` list
- [ ] With the project's limit reached by crew agents, a Commander or General turn starts at once and never goes `.waiting`. Crew agents still queue at the limit, and the Commander doesn't count toward it
- [ ] Pilots, builders, checkers and the merge agent still have stdin closed and the linger kill after their result (existing linger tests pass)
- [ ] The Commander and General prompts describe them as normal Claude Code assistants whose one extra is drafting specs and handing background or long work to Pilots. Pilot and crew prompts are unchanged
- [ ] Unit tests cover each item above, and the touched SaturnCore suites (sessions, launch, runtime queue, roles, linger) pass under `timeout`

## Verification

Run the filtered SaturnCore suites for AgentSession, ClaudeLaunch, the runtime queue, roles and linger under timeout, using FakeClaude's new persistent mode. Then use a real daemon with the real `claude`: start a Commander chat and have it run `sleep 20 && echo done` with run_in_background, then end its turn. Confirm the process is still alive, and that about 20 s later the Commander wakes on its own and reports 'done'. Send a message mid-turn and confirm it's taken in without waiting. Confirm the launch arguments have no `--tools`. With 4 crew agents running in the project, confirm the Commander still answers at once.
