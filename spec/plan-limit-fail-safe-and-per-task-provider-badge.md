---
title: Plan-limit fail-safe and per-task provider badge
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Builds the plan-limit guard, graceful hold, auto-resume, failover, threshold setting and protocol fields in SaturnCore", model: opus, model_reason: Engine and protocol work in the run pipeline}
  - {role: developer, name: Mac UI Dev, reason: "Builds the provider badges, the plan_limit hold card with Resume anyway, the threshold setting and the Commander/General banner in Saturn/ and SaturnUI", model: sonnet, model_reason: UI work against a frozen contract}
  - {role: developer, name: Web Dev, reason: Mirrors the protocol in web/src/protocol.ts and adds the badge and the paused card to Saturn Remote, model: sonnet, model_reason: Small client change against a frozen contract}
  - {role: code-reviewer, name: Reviewer, reason: "Reviews all three branches against the spec, with a focus on the hold and resume state machine", model: opus, model_reason: Concurrency in the run engine needs a careful review}
  - {role: qa-tester, name: QA, reason: "Runs the touched suites, the unsigned build and the screenshots on the merged work", model: sonnet, model_reason: Runs scripted checks}
owner: ""
linked_runs: [160]
created: 2026-12-13
brief: "When a Claude or Antigravity plan window reaches 90%, Saturn lets in-flight agent turns finish, holds that provider's runs, and resumes them automatically when the window resets. Every task shows a Claude / Antigravity badge for the provider its agents run on."
---

## Summary

Saturn already reacts after a provider is rate limited (AgentRuntime.markProviderLimited plus autoFailover), but by then agents have failed mid-step. This adds a proactive guard. The daemon watches PlanLimits. For Claude it checks the session and weekly windows. For Antigravity it checks each quota group, where utilization = 1 − remaining. When any window a provider depends on reaches a configurable threshold (default 90%), the daemon trips a plan-limit guard for that provider until that window's resetsAt. Each active run whose agents use the tripped provider is then held gracefully. Agent turns already running finish normally, but no new step, turn or crew spawn starts on that provider. When the last in-flight turn ends, the run moves to a new HoldReason `.planLimit` with a notice such as "Paused: Claude weekly limit at 91% — resumes Dec 14, 09:00". When the poller sees the window reset (now ≥ resetsAt, or utilization back under the threshold), the guard clears, plan-limit holds resume automatically, and a notice says so. The user can press "Resume anyway" to override the guard for that run. If autoFailover is on and the other provider is available and under its own threshold, the run's remaining steps fail over to the other provider instead of pausing, using ProviderFailover.fallbackModel, and the badge reflects the switch. Commander and General chats are never blocked. They show a warning banner instead, because they are interactive. Above 75%, the PlanLimitsPoller polls every 60 s instead of every 5 min so the guard trips close to 90%. The provider badge comes from the models of the task's Pilot and crew: an "agy:" prefix means Antigravity, otherwise Claude. It is shown on the sidebar task row, the task chat header, the right-side task pane and the web client. A task that used both providers shows both badges. Split: Engine (opus) owns Packages/SaturnCore: the guard, the hold reason, auto-resume, the settings key, the protocol fields and their tests. Mac UI (sonnet) owns Saturn/ and Packages/SaturnUI: the badge, the paused hold card with Resume anyway, the threshold setting and the Commander/General banner. Web (sonnet) owns web/: mirroring the protocol, the badge and the paused card. The builders work against the frozen contract below, so their files don't overlap.

## Interfaces

- SaturnCore: `HoldReason.planLimit = "plan_limit"` with requestKind `.planLimit` (new ChatRequestKind "plan_limit") and actions `[.continue, .fail]`, where `.continue` means Resume anyway
- SaturnCore: `struct PlanLimitGuard: Codable, Sendable, Hashable { provider: AgentProvider; window: String /* "session" | "week" | antigravity group name */; utilization: Double /* 0...1 */; resetsAt: Date? }`, computed by `PlanLimitGuard.tripped(limits: PlanLimits, threshold: Double) -> [PlanLimitGuard]`
- SaturnCore: `AgentProvider.forModel(_ id: String) -> AgentProvider` ("agy:" prefix → .antigravity, else .claude)
- Settings key `planLimitThreshold` (Double, default 0.9, range 0.5...0.99) and command `settings.setPlanLimitThreshold {"threshold": 0.9}`
- Protocol: the task/chat summary JSON gains `"providers": ["claude"|"antigravity"]` (ordered by first use, never empty for a task with a Pilot)
- Protocol: the run hold JSON gains `"planLimit": {"provider": "claude", "window": "week", "utilization": 0.91, "resetsAt": "ISO8601"}` when reason == "plan_limit"
- Protocol: the daemon state gains `"planLimitGuards": [PlanLimitGuard]` and an event `planLimit.changed {"guards": [...]}`
- Existing command `run.resolveHold {"runId", "action": "continue"}` on a plan_limit hold = Resume anyway (it overrides the guard for that run until the guard next trips on a new resetsAt)

## Out of scope

- Per-model (rather than per-provider window) limits
- Pausing or blocking Commander, General or merge-agent chats (they get a banner only)
- API-key (pay-per-token) Claude mode: there is no plan window, so the guard never trips
- Interrupting an agent mid-turn

## Acceptance criteria

- [ ] When fake PlanLimits report Claude week utilization 0.91 with threshold 0.9, a running Claude-only run starts no new steps or crew turns, its in-flight turn completes, and the run then shows a plan_limit hold whose notice names the provider, the window, the percent and the reset time
- [ ] When the window resets (fake clock passes resetsAt, or utilization drops below the threshold), the run resumes automatically without user input and a resume notice is posted
- [ ] Resume anyway (run.resolveHold continue) resumes a plan_limit-held run while the guard is still tripped
- [ ] With autoFailover on and Antigravity available and under its threshold, a Claude run fails over to Antigravity models instead of pausing; with autoFailover off it pauses
- [ ] An Antigravity quota with remaining 0.08 trips the guard for Antigravity runs only, and Claude runs keep going
- [ ] Commander and General chats are not held when a guard is tripped and show a warning banner in the Mac app
- [ ] The poller polls every 60 s while any window is at or above 75%, and every 5 min otherwise
- [ ] The threshold is configurable in Settings (default 90%) and persists across daemon restarts
- [ ] Every task row in the sidebar, the task chat header, the right-side task pane and the web task list show a Claude or Antigravity badge from the task's agent models; a task that used both shows both
- [ ] Unit tests cover PlanLimitGuard.tripped, AgentProvider.forModel, the hold/auto-resume and failover paths; the SaturnCore suites for Usage and Pipeline, the SaturnUI tests and web npm test are green
- [ ] Light and dark render-view screenshots of the badge and the paused hold card, plus phone-width web screenshots, are attached

## Verification

Engine: run filtered `swift test` suites with a fake PlanLimits source and a fake clock to drive trip → graceful hold → auto-resume, the failover path and the Resume anyway path end to end through the daemon commands. Mac: build unsigned, then take render-view screenshots of the task row/header/pane badges, the plan_limit hold card and the Commander banner in light and dark. Web: npm test, npm run build, then npm run screenshots of the badge and paused card at phone width.
