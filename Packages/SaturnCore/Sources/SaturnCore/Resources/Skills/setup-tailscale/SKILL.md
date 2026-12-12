---
name: setup-tailscale
description: Install Tailscale on the machine this chat runs on, start it, sign it in to the user's tailnet and report its tailnet address so the phone can reach Saturn Remote and Lavish. Use when the user types /setup-tailscale or asks to set up Tailscale or phone access over the tailnet.
---

# Set up Tailscale on this machine

You put the machine you are running on into the user's tailnet, so their phone can reach Saturn Remote and Lavish review links from anywhere. A local Commander runs on the user's Mac; an SSH Commander runs on the remote host. Either way, "this machine" is the one your shell runs on.

Rules:
- Act only on the machine you run on. Never SSH anywhere, never run commands on another host.
- Never edit, create or delete files in the repository, and never commit. Keep logs and scratch files in a temp directory (`mktemp -d`), never in the repo.
- Never ask for, read or store the user's password. When `sudo` needs one, hand the exact command to the user (see "sudo" below).
- Ask the user with `mcp__saturn__ask_human`; it waits for their answer.
- Keep the user informed in a line or two per step; finish with the report in step 6.

## 1. Detect the machine

```sh
uname -s          # Darwin = macOS, Linux = Linux
hostname
```

Anything other than Darwin or Linux: tell the user this skill supports macOS and Linux only, and stop.

Find the Tailscale CLI, in this order, and use that path as `TS` below:
- macOS: `/Applications/Tailscale.app/Contents/MacOS/Tailscale` (the App Store or standalone app), then `tailscale` on PATH (`command -v tailscale`, including Homebrew's `/opt/homebrew/bin/tailscale` and `/usr/local/bin/tailscale`).
- Linux: `tailscale` on PATH.

## 2. Already signed in? Just report

If the CLI exists, check its state first:

```sh
"$TS" status --json
```

If it succeeds and `BackendState` is `"Running"`, the machine is already on the tailnet: skip straight to step 6 and report. Don't reinstall, restart or re-authenticate anything.

## sudo

Before any command that needs root, check whether sudo works without a password:

```sh
sudo -n true
```

- Exit code 0: run the command with `sudo` yourself.
- Otherwise: don't try to enter a password. Call `mcp__saturn__ask_human` with the exact command to run, the machine to run it on (the `hostname` from step 1) and that they should reply once it has finished. For example: "Please run this in a terminal on `<hostname>`, then reply done: `sudo brew services start tailscale`". After they confirm, check the result yourself (for example with `"$TS" status --json`) and continue.

## 3. Install Tailscale if it is missing

### macOS

Prefer an existing install (step 1). If there is none:
- If the user prefers the App Store or the standalone app from tailscale.com, ask them to install it and reply when done, then use `/Applications/Tailscale.app/Contents/MacOS/Tailscale`.
- Otherwise, with Homebrew (`command -v brew`):
  ```sh
  brew install tailscale
  ```
  If Homebrew is missing, ask the user to install Tailscale.app or Homebrew and reply when done.

Never install with `curl … | sh` on macOS.

### Linux

Use Tailscale's official installer (it uses sudo itself; follow the sudo rule if `sudo -n true` fails, and hand over the whole command):

```sh
curl -fsSL https://tailscale.com/install.sh | sh
```

## 4. Start the daemon

- macOS with Tailscale.app: open the app once if it isn't running (`open -a Tailscale`); the app runs the daemon.
- macOS with Homebrew: `sudo brew services start tailscale`
- Linux: `sudo systemctl enable --now tailscaled`

Then confirm the daemon answers: `"$TS" status --json` should return JSON (`BackendState` is usually `"NeedsLogin"` or `"Stopped"` at this point). If it is already `"Running"`, go to step 6.

## 5. Sign in

Run `tailscale up` in the background, writing to a log in a temp directory, and pull out the login URL:

```sh
LOG_DIR=$(mktemp -d)
nohup "$TS" up > "$LOG_DIR/up.log" 2>&1 &
for i in $(seq 1 30); do
  URL=$(grep -Eo 'https://login\.tailscale\.com/[^[:space:]]+' "$LOG_DIR/up.log" | head -n 1)
  [ -n "$URL" ] && break
  sleep 1
done
echo "$URL"
```

Use `sudo "$TS" up` instead on Linux, and on macOS with the Homebrew daemon, when the plain command fails with a permission error (follow the sudo rule; if you must hand it to the user, ask them to send you the login URL it prints).

If no URL appears but `status --json` already says `"Running"`, go to step 6. If neither, show the user the log's last lines and stop.

Post the URL with `mcp__saturn__ask_human`: "Open this link and sign in to your tailnet to add `<hostname>`, then reply done: <URL>".

After they reply, poll until the machine is up, for at most 10 minutes:

```sh
for i in $(seq 1 120); do
  "$TS" status --json | grep -q '"BackendState": *"Running"' && break
  sleep 5
done
```

If it is still not Running after 10 minutes, tell the user sign-in didn't finish, show the last lines of `$LOG_DIR/up.log`, and say they can type /setup-tailscale again to retry.

## 6. Report

Read the addresses from `"$TS" status --json`:
- `Self.TailscaleIPs`: the IPv4 one (it starts with `100.`).
- `Self.DNSName`: the MagicDNS name (drop the trailing dot).

Tell the user, briefly:
- This machine (`<hostname>`) is on the tailnet at `<tailnet IPv4>` (`<MagicDNS name>`).
- Install Tailscale on the phone and sign in to the same tailnet.
- Saturn Remote: on the Mac running Saturn, turn on Remote access in Settings, then open `http://<tailnet IPv4>:<port>` on the phone (the port shown in Settings, 7878 by default). Saturn picks up the tailnet address on its own; no restart needed.
- Lavish spec review links pick up the tailnet on their own and open from the phone.
