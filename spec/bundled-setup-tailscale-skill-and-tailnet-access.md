---
title: Bundled /setup-tailscale skill and tailnet access for Saturn Remote
status: in-progress
version: 1
workers:
  - {role: developer, name: Core Dev, reason: "Writes the skill, generalizes SaturnSkills and ChatCommand, adds the guide lines, and adds tailnet support and the re-scan to RemoteAccessAddresses and RemoteAccessServer, with tests. Owns Packages/SaturnCore only", model: opus, model_reason: Server listener lifecycle and skill plumbing in the engine}
  - {role: developer, name: App Dev, reason: "Labels tailnet addresses and updates the copy and warning in RemoteAccessSettingsView, plus a render-view fixture. Owns Saturn/Views/Settings/RemoteAccessSettingsView.swift and the fixture only", model: sonnet, model_reason: Small UI copy and label change against the frozen isTailnet function}
  - {role: code-reviewer, name: Code Reviewer, reason: "Checks both branches against the spec, especially listener rebinding, the address filtering and the skill's sudo safety", model: opus, model_reason: "Network binding and the skill's safety need careful review"}
  - {role: qa-tester, name: QA, reason: "Merges, runs the touched suites and the build, reviews screenshots, and dry-runs the skill's read-only steps", skills: [qa-engineer], model: sonnet, model_reason: Runs the defined checks}
owner: ""
linked_runs: [110]
created: 2026-12-12
brief: "This ships a bundled saturn:setup-tailscale skill. Typing /setup-tailscale in a Commander chat installs and signs in Tailscale on that Commander's machine: the Mac for a local Commander, the SSH host for an SSH Commander. Saturn Remote also starts accepting and binding Tailscale (100.x) addresses, so the phone can reach Saturn Remote and Lavish over the tailnet."
---

## Summary

Saturn already bundles one skill, rate-repo. It lives in Resources/Skills, is installed as the `saturn` plugin through `SaturnSkills.installPlugin`, and is passed to chat-owning Claude agents with `--plugin-dir`. Typing /rate-repo is rewritten to the qualified name.

This work adds a second skill, `setup-tailscale`, and generalizes that slash-command plumbing so it isn't hard-wired to rate-repo. The skill always runs on the machine its Commander runs on: a local Commander's agent process runs on the Mac, and an SSH Commander's runs on the remote host under its saturnd. So "install on the right machine" just means "install on the machine the skill runs on". The skill never SSHes anywhere itself.

The skill:
1. Detects the OS.
2. Installs Tailscale if it's missing.
3. Starts the daemon.
4. Runs `tailscale up` in the background and captures the login URL.
5. Posts the URL with ask_human and waits for the user to approve it.
6. Polls `tailscale status --json` until it is Running.
7. Reports the machine's tailnet IP and MagicDNS name, and how to reach Saturn Remote and Lavish from the phone.

Saturn Remote's server today accepts only loopback and RFC 1918 addresses, and it binds only the addresses it saw at start. It will now also accept 100.64.0.0/10 addresses found on utun interfaces, and re-scan so that a tailnet address appearing after start gets bound without a restart. Lavish already detects and binds Tailscale, so it needs no change.

Split:
- Core Dev (opus) owns Packages/SaturnCore: the skill, SaturnSkills, ChatCommand, the guide text, RemoteAccessAddresses and RemoteAccessServer, plus their tests.
- App Dev (sonnet) owns Saturn/Views/Settings/RemoteAccessSettingsView.swift only. It labels tailnet addresses and updates the copy.

The two branches can't interfere: they own disjoint files, and the app side builds only on the frozen `RemoteAccessAddresses.isTailnet(_:)` function.

## Interfaces

- New resource `Packages/SaturnCore/Sources/SaturnCore/Resources/Skills/setup-tailscale/SKILL.md`. Frontmatter: `name: setup-tailscale`, plus a description saying to use it when the user types /setup-tailscale or asks to set up Tailscale or phone access over the tailnet. Installed with the existing `saturn` plugin and qualified as `saturn:setup-tailscale`.
- Skill steps on macOS. Prefer an existing install: Tailscale.app's CLI at `/Applications/Tailscale.app/Contents/MacOS/Tailscale`, or `tailscale` on PATH. Otherwise install with `brew install tailscale` and start the daemon with `sudo brew services start tailscale`. The skill may also use the App Store or standalone app if the user prefers. Never use `curl | sh` on macOS.
- Skill steps on Linux. Install with Tailscale's official `curl -fsSL https://tailscale.com/install.sh | sh`, then run `sudo systemctl enable --now tailscaled`.
- Skill rule for sudo. When sudo needs a password (checked with `sudo -n true`), the skill gives the user the exact command to run and the machine to run it on, and continues once they confirm. It never asks for or stores the user's password.
- Skill sign-in. Run `tailscale up` (with `sudo` where needed) in the background, writing to a log, and extract the `https://login.tailscale.com/...` URL. Post it with `mcp__saturn__ask_human`, then poll `tailscale status --json` until `BackendState == "Running"`, giving up after 10 minutes. Then report `Self.TailscaleIPs` (IPv4) and `Self.DNSName`. Idempotent: when already Running, the skill only reports the addresses.
- Skill final report: the machine's tailnet IPv4 and MagicDNS name, a reminder to install Tailscale on the phone and sign in to the same tailnet, and, on the Mac running Saturn, the Saturn Remote URL `http://<tailnet-ip>:<port>` after remote access is turned on in Settings. Lavish review links pick up the tailnet on their own. The skill never edits repo files and never commits.
- Generalized SaturnSkills. Add `setupTailscale = "setup-tailscale"` and a `bundledCommands: [String]` list. `qualifyingCommand(_:)` rewrites `/<name>` to `/saturn:<name>` for every bundled skill. `isRateRepo` keeps its current behavior.
- New `ChatCommand.setupTailscale = "setup-tailscale"` with summary "Install and sign in Tailscale on this chat's machine" and `runsLocally == false`. It then appears in the app's slash list through `ChatCommand.allCases`.
- The Commander and General guide text (`AgentRuntime+Guides.swift` and `RoleDefinition.swift`) gains one line: when the user types `/setup-tailscale`, follow the bundled `saturn:setup-tailscale` skill.
- Frozen contract: `RemoteAccessAddresses.isTailnet(_ address: String) -> Bool` is true for IPv4 addresses in 100.64.0.0/10. `isAllowed` is now loopback, local network or tailnet. `current()` returns loopback, then local-network addresses on `en*` interfaces, then tailnet addresses on `utun*` interfaces, with no duplicates.
- RemoteAccessServer re-scans `addressSource()` every 15 s while running (injectable interval for tests). It binds any newly allowed address on the same port and stops listeners whose address disappeared. `status.addresses` reflects what is currently bound. There is no daemon protocol change, so `web/src/protocol.ts` is untouched.

## Out of scope

- Tailscale Serve or Funnel, HTTPS certificates and public exposure
- Using MagicDNS hostnames for Saturn Remote URLs (IP only); Lavish already handles MagicDNS
- Installing Tailscale on the phone, or managing tailnet ACLs and admin-console settings
- Auth-key or unattended sign-in
- Changing Lavish (it already detects Tailscale)
- Windows hosts
- Web client changes

## Acceptance criteria

- [ ] `SaturnSkills.installPlugin` writes `skills/setup-tailscale/SKILL.md` next to rate-repo, and an existing test is extended to cover it
- [ ] Sending `/setup-tailscale` in a chat reaches the agent as `/saturn:setup-tailscale`, while `/rate-repo` behavior is unchanged (unit tests on `qualifyingCommand`)
- [ ] `/setup-tailscale` shows in the app's slash-command list with its summary (ComposerCompletion test)
- [ ] SKILL.md covers macOS and Linux install, the sudo hand-off without asking for a password, background `tailscale up` with the login URL posted via ask_human, polling status to Running with a timeout, the idempotent already-signed-in path, and the final report
- [ ] The skill never edits or commits repo files and never SSHes; it acts on the machine it runs on
- [ ] `isTailnet` is true for 100.64.0.1 and 100.127.255.254, and false for 100.63.255.255, 100.128.0.1 and 8.8.8.8. `isAllowed` accepts tailnet addresses. RemoteAccessPairingTests is updated, since 100.64.0.1 is currently asserted as refused.
- [ ] `current()` picks up 100.x addresses on utun interfaces and ignores 100.x addresses on other interfaces (unit test on the interface parser)
- [ ] With the server running, a tailnet address that appears later gets bound within one re-scan interval, and one that disappears gets unbound (RemoteAccessServerTests with an injected address source and a short interval)
- [ ] Remote access Settings labels tailnet addresses "Tailscale". The "Listening on" detail and the page subtitle mention Tailscale. The "isn't on a local network" warning doesn't show when a tailnet address is bound.
- [ ] Light and dark render-view screenshots of RemoteAccessSettingsView with a tailnet address in the fixture
- [ ] Targeted SaturnCore suites (SaturnSkills, ComposerCompletion, RemoteAccessPairing, RemoteAccessServer) pass under `timeout`, and the unsigned agent build succeeds

## Verification

Core Dev runs the targeted SaturnCore suites. They then check the installed plugin directory: run installPlugin into a temp AppPaths, list it, and read the skill. App Dev builds unsigned and captures render-view light and dark screenshots of the Remote access settings with a 100.x address. QA merges both branches, runs the touched suites and the build, and reviews SKILL.md against the criteria. QA also dry-runs the skill's detection and status steps on the host: `which tailscale` and `tailscale status --json` if it's present, read-only, with no install. The user does the real end-to-end check: type /setup-tailscale in a local Commander and in an SSH Commander, approve the login link, then open Saturn Remote and a Lavish link from the phone over the tailnet.
