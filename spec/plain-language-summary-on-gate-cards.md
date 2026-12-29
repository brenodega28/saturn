---
title: Plain-language summary on gate cards
status: in-progress
version: 1
workers:
  - {role: developer, name: Gate Dev, reason: Writes the summary generator and checks both cards, model: sonnet, model_reason: "Small, well-scoped change"}
  - {role: code-reviewer, name: Reviewer, reason: Checks the wording and that no details are lost, model: sonnet, model_reason: Small diff}
owner: ""
linked_runs: [135]
created: 2026-12-29
brief: Gate cards open with a short plain-words summary of what was found and what it means. The current technical bullets move into Details.
---

## Summary

The gate hold card currently shows the raw `GateReport.details` bullets as its body. For example: "• Decide: Large change: 453 lines in 5 files (Builder 36) That's more than the 400-line, 25-file limit… • Warning: Complexity grew by 60 branches (…/OversightScheduler.swift)…". That's hard to scan. Replace the hold body built in RunEngine+Execution.swift completeWork (the `.gates` hold) with a quick, comprehensible summary generated in SaturnCore. Add a `GateReport.plainSummary` (or similar) built from the findings' kind, value, limit, file and agent. It is one or two short sentences in plain words: what was found, whether it's a bug or just a size or style signal, and what each choice means. Example for the current case: "Builder 36's change is big (453 lines, limit 400) and OversightScheduler.swift got a lot of new branching. Neither is a bug: continue if the work belongs together, or send it back to split it up." Give every GateFinding.Kind (size, secret, dependency, duplication, complexity, evidence, criteria) a short phrase, plus a generic fallback. Secrets and failing criteria must read as real risks, not style. Keep the full technical text available. The macOS GateCard (Saturn/Views/Chat/GateCard.swift, GateCardModel.swift) and the web GateCard (web/src/components/GateCard.tsx) already render the structured findings under Details from the gate output. Confirm that every finding's title and detail still appears there. If either client relies on the body for details (for example the web fallback at GateCard.tsx:19-20 when no findings parse), make sure that path still shows the full text, for example by falling back to GateReport.details. Don't change the card title or buttons. No protocol shape change.

## Interfaces

## Out of scope

- Asking an LLM to write the summary
- Changing gate thresholds or the card's buttons
- The Pilot's own recommendation text

## Acceptance criteria

- [ ] A gates hold's body is a plain summary of at most about 2 sentences and no bullet list, and it mentions each blocking finding in plain words.
- [ ] Each GateFinding.Kind has a tested phrase. Secret and criteria findings are worded as risks to check, and size, complexity and duplication as size or style signals.
- [ ] Expanding Details on the macOS and web gate cards shows every finding's full title and detail, as today.
- [ ] Unit tests cover the summary for the 453-line size plus complexity case and at least one secret case. The touched SaturnCore suites pass under timeout, and `npm test` passes if web/ changes.
- [ ] render-view light and dark screenshots of the macOS gate card are attached, plus a phone-width web screenshot if web/ changes.
- [ ] No daemon command or JSON shape changes.

## Verification

Unit-test the summary generator, then render the macOS GateCard fixture with the new body in light and dark and check that Details still lists both findings.
