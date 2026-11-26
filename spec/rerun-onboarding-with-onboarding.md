---
title: Rerun onboarding with /onboarding
status: in-progress
version: 1
workflow: feature-delivery
workers:
  - {role: builder, name: Onboarding Command Builder, reason: "Builds the shared setup function, the daemon command, the Lead session restart and both composers in one task. The composer can't be tested without the command, and the command can't be tested without the setup.", model: opus}
  - {role: checker, name: QA, reason: Runs the engine and web tests and walks through /onboarding in the app and the web client with fresh eyes., skills: [qa-engineer], model: sonnet}
owner: ""
linked_runs: [41]
created: 2026-11-26
---

## Summary

Add an /onboarding command to Saturn's chat box in the Mac app and the web client, so a user can rerun onboarding for a project whenever they want. Typing "/" shows a small suggestion list with /onboarding. Sending /onboarding doesn't reach the Lead as text. Saturn handles it on the host: it reruns the deterministic setup (scan, checks, permissions, .gitignore, default workflows, AGENTS.md), turns the current chat into an onboarding chat (isOnboarding = true), and restarts the Lead's session so its next turn gets the onboarding instructions and the propose_setup tool. It then sends the Lead the onboarding prompt with the fresh scan summary. Before this, onboarding only ran on first setup or after a forced version bump, and a manual trigger was out of scope in the original onboarding spec. Because the deterministic setup moves from the Mac app's DaemonWorkspace+Setup into a SaturnCore function the daemon calls, the web client gets the same behaviour.

## Interfaces

- SaturnCore: ProjectSetup.rerun(project:) (or similar), the scan + ProjectSetupPlan.recommended + apply + settings update + AGENTS.md step pulled out of DaemonWorkspace+Setup.applyRecommendedSetup so the app's first-time setup and the new command share it.
- Daemon command ChatCommands.RerunOnboarding { chatID: Int64 } -> Chat, name "chat.rerunOnboarding". It reruns the setup, sets the chat's isOnboarding to true, ends the chat's current Lead session, posts a Saturn note in the chat ("Onboarding restarted" plus the scan summary), and sends LeadChat.onboardingPrompt to a fresh Lead session. It fails with a clear CommandFailure for remote projects and for chats with an active run.
- LeadChat.rerunOnboarding(in chat:, project:, scan:), the engine side of the command. It reuses onboardingPrompt, with wording that says onboarding was restarted by the user, not opened by Saturn.
- Chat composer (Mac ChatColumn and web screens/Chat.tsx): a slash-command list. Typing "/" at the start of an empty input shows a small popover listing /onboarding with a one-line description ("Rerun project onboarding with the Lead"). Arrow keys or a click select it, and Tab or Return fills it in. Sending exactly /onboarding (trimmed) calls chat.rerunOnboarding instead of sending a message. In the new-chat composer (no chat yet), Saturn creates the chat first and then converts it. The command list is a small shared definition so more commands can be added later.
- web/src/commands.ts and protocol.ts: the chat.rerunOnboarding command for the web client.

## Out of scope

- Any slash command other than /onboarding.
- A Claude skill file in .claude/skills/onboarding. Saturn catches the command itself.
- Changing the onboarding instructions, propose_setup, the setup card or onboarding versioning.
- Onboarding remote (SSH) projects. The command returns an error for them.
- Committing the files the setup writes.

## Acceptance criteria

- [ ] In the Mac app and the web client, typing "/" in an empty chat input shows a suggestion list containing /onboarding. Picking it fills the input, and typing anything that doesn't match closes the list.
- [ ] Sending /onboarding in an existing chat posts no user message to the Lead as plain text. The chat becomes an onboarding chat (isOnboarding = true in the DB) and shows a Saturn note that onboarding restarted.
- [ ] Before the Lead replies, the deterministic setup has run again: .saturn/workflows holds the recommended workflows, and .saturn/permissions.yaml, .saturn/.gitignore and AGENTS.md exist.
- [ ] The Lead's next turn has the onboarding instructions in its prompt and the propose_setup tool. It follows the onboarding steps (mission/vision or asking about an empty repo, then the spec folder, then agents and workflow), and Apply on its card writes the files and .saturn/onboarding.yaml as before.
- [ ] Sending /onboarding in the new-chat composer creates a chat and onboards in it.
- [ ] Running /onboarding in a project whose onboarding.yaml already records the bundled version still works.
- [ ] /onboarding in a remote project, or in a chat with an active run, shows an error and changes nothing.
- [ ] The first-time setup path (opening a project with no .saturn/) still works and uses the shared setup function.
- [ ] Engine tests cover RerunOnboarding: the flag flips, the setup files are written, the remote and active-run cases are rejected, and propose_setup becomes available to that chat's Lead. `swift test --package-path Packages/SaturnCore` passes, and the web client builds and its tests pass.

## Verification

Run `swift test --package-path Packages/SaturnCore`, build the Saturn scheme, and build and test the web client. In the Mac app, open an already onboarded local project, start a normal chat, type "/" and check the suggestion list, then send /onboarding. Check that the Saturn note appears, the .saturn/ setup files are rewritten, and the Lead starts the onboarding steps and proposes a setup card. Apply it and check the files on disk. Repeat from the web client and from the new-chat composer. Try it on a remote project, and in a chat with an active run, and check that it's refused.
