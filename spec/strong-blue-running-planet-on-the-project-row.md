---
title: Strong blue running planet on the project row
status: in-progress
version: 1
workers:
  - {role: developer, name: App Dev, reason: "Swaps the token, updates its tests and captures screenshots", model: sonnet, model_reason: Tiny UI colour change in a few files}
  - {role: code-reviewer, name: Reviewer, reason: Checks the diff and the light and dark screenshots against the criteria, model: sonnet, model_reason: Very small diff}
owner: ""
linked_runs: [175]
created: 2026-12-30
brief: "The sidebar planet turns a strong, saturated blue instead of green while a project's apps run."
---

## Summary

The user finds the green running planet on the sidebar project row "radioactive" and wants a stronger blue. CommanderGlyph (Saturn/Views/MainWindow/Sidebar/CommanderRow.swift:125) tints SaturnMark with Tokens.spaceGreen while apps run. That is the only app use of the token found by grep. In Packages/SaturnUI/Sources/SaturnUI/Tokens.swift, replace spaceGreen with a spaceBlue token, starting from dark 0x2E8BFF and light 0x0A5FE0, and use it for the running planet. The blue must be clearly more saturated than the pale accent (0x8EC5FF) and easy to tell from the still, blue-gray idle planet (Tokens.idle). Adjust the exact hex values if the screenshots show it too weak or too glowing. If spaceGreenBackground is unused, remove it; otherwise rename it and give it the matching blue. Update TokensTests and any render-view fixtures that name the old token or colour.

## Interfaces

## Out of scope

- Other greens, including Tokens.live, status dots and Run buttons
- The Run card's colours
- The app icon, launch splash and Explorer planet
- The web client

## Acceptance criteria

- [ ] While a project's apps run, its sidebar planet is a strong saturated blue with no green in its ring, rim, glint or halo, in light and dark
- [ ] The running planet is clearly distinguishable from the idle gray planet in both appearances, and it still animates only while apps run
- [ ] No spaceGreen or spaceGreenBackground references remain in Swift sources or tests
- [ ] Planet size, badges and row layout are unchanged
- [ ] The SaturnUI tests pass and the unsigned app build succeeds

## Verification

Run `timeout 600 swift test --package-path Packages/SaturnUI`, do the unsigned xcodebuild from AGENTS.md, and use scripts/render-view to capture the project row with running and idle planets in light and dark. Attach the screenshots.
