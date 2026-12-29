---
title: Crew agents never stall waiting on background work
status: in-progress
version: 1
workers:
  - {role: developer, name: Engine Dev, reason: "Engine change to agent session lifecycle, question watching and prompts", model: opus, model_reason: Session lifecycle and run-state work in the engine}
  - {role: code-reviewer, name: Engine Reviewer, reason: "Checks the new waits can't hang a run or hide a real stall", model: opus, model_reason: Subtle concurrency and lifecycle logic}
owner: ""
linked_runs: [129]
created: 2026-12-29
brief: "When a builder or checker ends its turn while its background jobs or watches are still running, Saturn now waits for them and wakes the agent with their output instead of killing them. Status-only questions and unanswered crew questions can no longer leave an agent idle with nothing to wake it."
---

## Summary

Task 232's Builder 33 stalled, and this fixes the cause. The builder started a real generate and an xcodebuild in the background, set up Monitor watches, then called ask_human with a status-only message ("no action needed"). That tool says "End your turn now", so it ended its turn. Saturn then stopped every background job and watch ("Claude Code was still running background tasks after its turn ended, so Saturn ended them"). The Pilot never answered the status message, and the missing-handoff reminder didn't fire because a question was open, so the builder sat idle until the user asked. Fix it in the engine: (1) When a crew agent (builder or checker) ends a turn with no handoff while background jobs or Monitor watches are running (task 224 already tracks background jobs in LiveAgent), keep the session alive instead of ending them. When they all finish, resume the agent with a message naming each job and its exit or output tail. Cap the wait (default 30 minutes, the same as Claude Code's background limit); at the cap, resume the agent and say what is still running. (2) Watch crew questions: if a crew agent's ask_human question has gone 5 minutes with no answer, remind the Pilot once. A crew ask_human that is clearly status only (it says no action or answer is needed) is answered automatically with "carry on and finish your task", or refused with a readable error telling the agent to keep working. (3) Stall nudge: a crew agent whose step is active, that has no turn running, no handoff, no open question and no background work gets the existing "you ended your turn without calling …" nudge. Keep today's two-strikes limit. (4) Prompt changes in the crew and Pilot prompts: ending a turn does not keep background work alive unless Saturn is waiting on it; wait in the foreground with Bash (up to a 10-minute timeout) or an until-loop for long waits; ask_human is only for questions that need an answer. In the Pilot's guidance for an idle crew agent, stop recommending background jobs.

## Interfaces

## Out of scope

- UI changes
- Pilot or Commander sessions, except the Pilot prompt guidance

## Acceptance criteria

- [ ] A crew agent that ends its turn with running background jobs or watches is not killed. It is resumed with their results when they finish, or at the wait cap with what is still running.
- [ ] A crew ask_human question left unanswered for 5 minutes reminds the Pilot. A status-only crew ask_human doesn't leave the agent idle.
- [ ] A crew agent with an active step, no turn running, no handoff, no open question and no background work is nudged automatically.
- [ ] The crew and Pilot prompts state the background-work and ask_human rules. The Pilot no longer advises using background jobs to stay active.
- [ ] Unit tests with FakeClaude cover: resume after background work finishes, resume at the wait cap, the unanswered-question reminder, status-only ask_human, and the idle nudge.

## Verification

Run the filtered SaturnCore suites for AgentRunDriver, background jobs, handoff and crew prompts under timeout. Add new FakeClaude-driven tests that reproduce the task 232 stall (background Monitor, then a status ask_human, then end of turn) and show that the agent resumes without the user.
