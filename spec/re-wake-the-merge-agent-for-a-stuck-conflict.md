---
title: Re-wake the merge agent for a stuck conflict
status: in-progress
version: 1
workers:
  - {role: developer, name: Merge Dev, reason: Fixes the merge agent retry and recovery in SaturnCore, model: opus, model_reason: Engine work on the merge queue}
  - {role: code-reviewer, name: Merge Reviewer, reason: "Checks the retry can't double-assign or loop", model: sonnet, model_reason: "Small, focused diff"}
owner: ""
linked_runs: [164]
created: 2026-12-30
brief: "When the merge agent gives up or is gone, a conflicted merge stays \"resolving\" forever. The Commander's message_merge_agent and daemon restart should wake a merge agent and hand it the conflict again."
---

## Summary

Today MergeAgents.turnEnded gives up after two turns without a report and calls finish, leaving the MergeQueueItem in conflict/resolving with no job. MergeQueue.recover() only requeues merging items and kicks queued ones, so conflict/resolving items are never re-handed after a restart, and message_merge_agent fails with "This project has no merge agent yet" when no unarchived merger exists. Fix: (1) message_merge_agent, when no merge agent is working on the project but an item is in conflict or resolving, re-assigns that item to the merge agent (creating one if needed) with the conflict prompt plus the Commander's text, instead of refusing; (2) MergeQueue.recover() re-wakes the merge agent for every conflict/resolving item; (3) the give-up message tells the Commander it can retry with message_merge_agent. Live case: task 277 sits in 'conflict · resolving' (Saturn/DaemonWorkspace.swift, web/test/protocol.test.ts) with no merge agent.

## Interfaces

## Out of scope

- UI changes
- Changing how conflicts are resolved

## Acceptance criteria

- [ ] message_merge_agent with no merge agent but a conflict/resolving item starts or reuses a merge agent and hands it that item's conflict prompt plus the message
- [ ] message_merge_agent still refuses when nothing is in conflict, resolving or failed
- [ ] After recover() a conflict/resolving item is assigned to a merge agent again
- [ ] The 'ended its turn twice' note says the Commander can retry with message_merge_agent
- [ ] Unit tests cover all three paths; filtered SaturnCore merge-queue suites pass under timeout

## Verification

Filtered SaturnCore suites (MergeQueue, MergeAgent, Handoff) under timeout, with new tests for the retry, recover and refusal paths.
