---
title: "The spec card replaces the agent's summary message"
status: in-progress
version: 1
workers:
  - {role: developer, name: Saturn Dev, reason: Prompt and result strings plus one drop rule in SaturnCore turn handling, model: sonnet, model_reason: "Small, well-scoped change in a few files"}
  - {role: code-reviewer, name: Reviewer, reason: "Checks the drop rule can't hide real messages", model: sonnet, model_reason: Short diff to review}
  - {role: qa-tester, name: QA, reason: Runs the fake-claude flows through the daemon, skills: [qa-engineer], model: sonnet, model_reason: Scripted daemon checks}
owner: ""
linked_runs: [91]
created: 2026-12-11
brief: "After drafting a spec, the Commander, General or Pilot ends its turn without writing a summary, because the spec card's quick view already gives it. Open decisions go to ask_human instead of a chat message."
---

## Summary

Today every draft_spec is followed by a chat message that repeats the spec card's brief and quick view, so the user reads the same thing twice. This change makes the card the reply. SaturnCore's draft_spec result, and the Commander, General and Pilot instructions, tell the agent to end its turn straight after a successful draft_spec (or a revision) without writing a summary. A decision the agent still needs from the user goes to ask_human rather than into chat text. Saturn also enforces it: if an agent's final text in a turn that called draft_spec only repeats the card, the daemon drops it. Any other text in the turn still shows. Only prompt and result strings in SaturnCore change, plus the drop rule; the app and web already render the card.

## Interfaces

- `specDraftReply` in Specs/AgentWorkflowDriver+Specs.swift adds: "The spec card shows the user the brief and quick view, so don't summarise the spec in the chat. End your turn now; put any decision you still need into ask_human."
- Same rule added to the draft_spec tool description (Handoff.swift), the Commander and Pilot instructions (AgentRuntime.swift) and the General instructions (General.swift)
- Drop rule in the chat-owner turn handling: a turn that called draft_spec successfully and ends with no other tool call after it posts no closing agent message

## Out of scope

- Changing the spec card's layout or the quick view's content
- reply_spec answers on the Lavish page
- Messages in turns that didn't call draft_spec

## Acceptance criteria

- [ ] With a fake claude that calls draft_spec and then writes closing text, the chat shows the spec card and no agent message after it
- [ ] Text the agent wrote before draft_spec in the same turn, or a turn where draft_spec failed, still appears
- [ ] A turn that calls draft_spec and then ask_human shows the card and the question, with no extra summary
- [ ] The draft_spec result, the tool description, and the Commander, Pilot and General instructions all say to end the turn without summarising and to use ask_human for open decisions; unit tests assert this
- [ ] Existing spec draft, Lavish review and task-creation tests stay green

## Verification

Run the SaturnCore suites for spec drafting, handoff and chat-owner prompts under timeout. Through the daemon with a fake claude, draft a spec in a Commander chat and check that the thread holds only the user message and the spec card. Repeat with a following ask_human and with a failing draft.
