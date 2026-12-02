---
title: Animated launch splash screen
status: in-progress
version: 1
workflow: saturn-delivery
workers:
  - {role: macos-app-builder, name: macOS App Builder, reason: Builds LaunchSplash and the animated SaturnMark in SaturnUI and wires it into RootView, model: opus}
  - {role: code-reviewer, name: Code Reviewer, reason: Reviews the branch against this spec and the design, model: opus}
  - {role: qa-tester, name: QA Tester, reason: "Runs the app, captures light/dark/reduce-motion screenshots and compares them with the design", skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [50]
created: 2026-12-02
---

## Summary

Replace the plain "Checking your setup…" ProgressView in RootView with the "Loading v6" design from the Saturn design canvas (artboard project/V6Loading.dc.html): a centred 260pt Saturn mark (no tile) with a breathing blue halo, a pulsing rim glow and a glint that orbits the ring; a 56pt semibold "Saturn" wordmark with a white→#CFE3FF vertical gradient; a 180×2pt track with a #8EC5FF shimmer bar sweeping across every 1.6s; the status line in 13pt secondary text fading 0.45↔1 every 2.4s; the app version in 11pt mono at the bottom; and a pure-black background with three soft radial glows (blue top-left, violet bottom-right, faint blue centre). The same splash also replaces the "Setting up <project>…" ProgressView, with that text as its status. Animations stop under Reduce Motion. Assumption: the splash is dark in both light and dark appearance, as the design is dark-only and it's a brand launch screen.

## Interfaces

- SaturnUI: `public struct LaunchSplash: View` — `init(status: String)`; full-window splash (background, animated mark, wordmark, progress bar, status, version)
- SaturnUI: `SaturnMark` gains an option to draw without the rounded tile and with the animated halo/rim/glint layers (e.g. `SaturnMark(style: .orbiting)`), keeping the current static icon look as the default
- Saturn/Views/RootView.swift: both ProgressView branches use `LaunchSplash(status:)`

## Out of scope

- FirstRunView, WelcomeView and the main window
- The macOS app icon and the web client
- Making the daemon check itself faster or adding real progress percentages (the bar stays indeterminate)
- A light-coloured variant of the splash

## Acceptance criteria

- [ ] Launching Saturn shows the new splash instead of the spinner while the setup check runs; it matches V6Loading.dc.html in layout, sizes, colours and copy ("Checking your setup…")
- [ ] The ring glint orbits (2.4s linear loop), the halo breathes, the rim glow pulses, the status text fades and the progress shimmer sweeps (1.6s ease loop)
- [ ] The version label shows the app's CFBundleShortVersionString
- [ ] Opening a project that needs setup shows the same splash with "Setting up <name>…"
- [ ] With System Settings › Accessibility › Display › Reduce motion on, nothing animates and the glint rests at a fixed position
- [ ] The splash looks identical in light and dark appearance and at the window's minimum size (960×620)
- [ ] VoiceOver reads "Saturn" and the status text; SaturnMark's existing static callers render unchanged
- [ ] swift test --package-path Packages/SaturnCore passes and the app builds with xcodebuild -scheme Saturn build

## Verification

Build with `xcodegen generate` then `xcodebuild -scheme Saturn build`, launch Saturn and capture the splash (slow the setup check or hold it in a debug preview if it flashes by too fast) in light and dark appearance, at default and minimum window size, plus one with Reduce Motion on; compare side by side against the V6Loading artboard. Open a project needing setup to see the "Setting up…" variant. Check other screens using SaturnMark still look the same.
