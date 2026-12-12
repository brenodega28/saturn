---
title: "Drop \"Commander\" from project row subtitles"
status: in-progress
version: 1
workers:
  - {role: developer, name: Developer, reason: "One-line subtitle change in CommanderRow.swift and web/src/fleet.ts, plus tests and screenshots", model: sonnet, model_reason: Tiny UI copy change}
  - {role: code-reviewer, name: Code Reviewer, reason: Quick check of both clients and the empty-host case, model: sonnet, model_reason: Tiny diff}
owner: ""
linked_runs: [118]
created: 2026-12-12
brief: "Project rows in the sidebar show only \"Local\" or \"SSH · <host>\", without the \"Commander ·\" prefix, on macOS and Saturn Remote."
---

## Summary

The Commander row subtitle reads "Commander · SSH · bgomes…". Drop the "Commander ·" prefix. The subtitle becomes "Local" for local projects and "SSH · <host>" for SSH projects. When the host name is empty or whitespace, show just "SSH". macOS: `Saturn/Views/MainWindow/Sidebar/CommanderRow.swift` line 15 (the default subtitle) and `location(remoteHost:)`. The accessibility label uses the same subtitle. Web: `web/src/fleet.ts` lines 33–34. Update any tests, render-view fixtures or web screenshots that assert the old string. The General row's own subtitle is unchanged.

## Interfaces

## Out of scope

## Acceptance criteria

- [ ] The macOS project rows show "Local" or "SSH · <host>", with no "Commander" text.
- [ ] An empty or blank host shows "SSH" with no trailing separator, on both macOS and web.
- [ ] Saturn Remote's project rows show the same subtitles.
- [ ] The General row's subtitle is unchanged.
- [ ] Tests asserting the old strings are updated, SaturnUI/SaturnTests and `npm test` stay green, and there are light/dark render-view screenshots of the sidebar plus phone-width web screenshots.

## Verification
