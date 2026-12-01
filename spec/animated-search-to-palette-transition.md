---
title: Animated search-to-palette transition
status: in-progress
version: 1
workflow: small-task
workers:
  - {role: builder, name: Builder, reason: "Builds the flight animation and the focus fix in ChatSidebar, CommandPalette, RootView and AppModel", model: opus}
  - {role: checker, name: Reviewer, reason: "Reviews the branch against the acceptance criteria, focusing on focus reliability and ⌘K regressions", model: opus}
owner: ""
linked_runs: [45]
created: 2026-12-01
---

## Summary

Clicking the sidebar Search pill (ChatSidebar.swift SearchChatsButton) plays an animation: a copy of the pill lifts from its spot in the sidebar, moves to the center of the window, then grows into the command palette's large search field (CommandPalette.swift), and the rest of the palette fades in. When the palette's search field appears, it gets keyboard focus every time, so the user can type straight away. Opening with ⌘K keeps today's instant open with no flight animation, because there's no on-screen pill to start from. Focus is fixed for both ways of opening.

## Interfaces

- AppModel: store the Search pill's frame in window coordinates (for example `var searchPillFrame: CGRect?`), filled in by SearchChatsButton with onGeometryChange
- AppModel.openPalette(_ mode:, from origin: CGRect? = nil): when there's an origin, the palette opens with the flight animation; without one (⌘K, menus) it opens as it does now
- CommandPalette: the palette header animates from the pill's frame to the window center, then to its final size and position near the top. Keep the code in a small private view or modifier, not spread through the body
- CommandPalette focus: set isFocused when the field becomes visible, after the animation finishes, on the next run loop. Today it happens in `.task`, which fires before the field can take focus

## Out of scope

- The web client's search (web/src/screens/ChatsDrawer.tsx)
- Any change to palette results, ranking or keyboard navigation
- An animation when the palette closes (it can simply fade out)
- Code finder and request list search fields

## Acceptance criteria

- [ ] Clicking the sidebar Search pill shows the pill moving from where it sits toward the window center, then growing into the palette's 56pt search header, with no jump or flicker at either end
- [ ] The whole animation takes about 0.4–0.6s and uses spring or ease curves
- [ ] Once the animation ends, the palette backdrop and its results/footer are visible, and the sidebar pill has its normal look again
- [ ] Each time the palette opens, by click or by ⌘K, its search field has keyboard focus, and typing at once goes into it with no extra click. This holds across repeated open/close cycles
- [ ] ⌘K, the menu command and paletteMode .agents still open the palette as they do now, with focus
- [ ] If the user starts typing during the animation, no characters are lost or sent to another view
- [ ] Esc and clicking the backdrop still close the palette, including during the animation
- [ ] With Reduce Motion on, the palette opens with a plain fade and still takes focus
- [ ] The app builds, and the existing SaturnCore tests pass

## Verification

Build and run the macOS app. Click the sidebar Search pill: watch the pill move to the center and become the palette search bar, then type at once with no extra click and check the results filter. Press Esc. Repeat 5 times. Press ⌘K: the palette appears with focus. Turn on Reduce Motion in System Settings → Accessibility → Display, click Search, and check you see a fade and the field has focus. Run `swift test` in Packages/SaturnCore and build the app scheme with xcodebuild.
