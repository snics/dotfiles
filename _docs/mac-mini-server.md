# Mac mini server — setup runbook

From "new Mac mini in the box" to "T3 Code + Nod reachable over Tailscale". The design behind it:
`docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md`; the flake: `nix/AGENTS.md`.

Conventions below: `<host>` is the name you choose (e.g. `mini-01`), `<user>` the macOS short
name of the admin account (e.g. `nico`). Commands marked **MacBook** run in your dotfiles checkout,
commands marked **mini** run on the Mac mini.

## 0. Once per fleet (MacBook)

1. **Tailscale admin console:** enable MagicDNS and HTTPS certificates. Add an SSH rule for tagged
   devices if you tag the minis (the default `autogroup:self` rule does not cover tagged devices).
   Optional: create a reusable, pre-approved auth key for the minis.
2. **Fleet SSH key:** `just fleet-key` — creates `~/.ssh/id_ed25519_fleet` (asks for a passphrase)
   and adds the public key under `nix/keys/ssh/<user>/`. Servers only switch password SSH off once
   such a key exists.
3. **sops admin key:** `just secrets-init` — creates `~/.config/sops/age/keys.txt` and adds its
   public key to `nix/keys/admins.age`. **Store the private key in 1Password** (it decrypts every
   server secret). `sops` and `age` come from `brew/Brewfile.60-security`.
4. **Break-glass VPN (UniFi gateway, optional but recommended):** Settings → VPN → VPN Server →
   WireGuard; restrict the VPN zone to the minis' SSH and the gateway; import the client config on
   the MacBook/iPhone WireGuard app. It reaches the LAN even when Tailscale is down.
5. Commit and push (`git push`) — the minis pull the configuration from GitHub. Until this branch
   is merged, bootstrap and deploy track `feat/nix-server-migration`.

## 1. Register the host (MacBook)

```bash
just host-add <host> server <user> t3-server,nod,ai-browser   # name, role, user, features
git add nix/hosts/hosts.toml .sops.yaml && git commit -m "✨ feat(nix): add <host>" && git push
```

## 2. Prepare the mini (at the device)

1. Connect **Ethernet** (and ideally a UPS).
2. macOS setup assistant: create the admin account `<user>` (short name must match the registry),
   sign in to the Apple ID only if you want to, **do not enable FileVault**.
3. System Settings → Users & Groups → **Automatically log in as `<user>`** (only possible with
   FileVault off). The auto-login session runs T3, clauth and Colima after every power loss.

## 3. Bootstrap (mini, in Terminal)

```bash
curl -fsSL https://raw.githubusercontent.com/snics/dotfiles/feat/nix-server-migration/_install/bootstrap-nix.sh \
  | bash -s -- <host> --branch feat/nix-server-migration
```

It installs the Command Line Tools, clones `~/.dotfiles`, installs Nix (official installer) and
runs the first `darwin-rebuild switch` (stable channel for servers). The first switch builds a few
things locally (e.g. clauth) — expect 10–20 minutes. At the end it prints the host's **age key**
and the next steps. Re-running it just switches again.

After this the mini has SSH (Remote Login) with your fleet key, never sleeps, restarts after a
power failure, downloads but does not install macOS upgrades, and runs tailscaled (logged out).

## 4. Secrets and first deploy (MacBook)

```bash
just host-register <host> <lan-ip-or-name>   # keyscan → age key into hosts.toml → .sops.yaml → updatekeys
just nod-secrets <host>                      # generates Nod's .env (+ optional Telegram bot token/user id)
just tailscale-authkey <host>                # optional: headless Tailscale enrollment (reads the key from stdin)
git add -A nix .sops.yaml && git commit -m "🔒 chore(nix): secrets for <host>" && git push
just deploy <host>
```

`deploy` refuses unpushed commits; on the mini it pulls, then runs the switch in a detached tmux
session (a Tailscale restart cannot kill it) and streams `~/Library/Logs/fleet-deploy.log`.

## 5. Sign-ins (mini, via `ssh <user>@<host>` or Screen Sharing)

| What | How |
|---|---|
| Tailscale (if no auth key was stored) | `sudo tailscale up` → open the URL. SSH, exit node and routes are applied automatically afterwards |
| Claude Code accounts | `clauth login <profile>` per account (profiles from `clauth/profiles.toml`); the clauth daemon starts on its own once a profile exists |
| Codex | `codex login --device-auth` |
| Claude Code settings / MCP servers | `bash ~/.dotfiles/_install/claude.sh` |
| T3 Code per-account homes and overlays | `bash ~/.dotfiles/_install/t3.sh` |
| T3 Code pairing | `~/.local/bin/t3 pair --tailscale --tailscale-serve-port 443`, scan/open on the MacBook desktop app and the iPhone app |
| Nod | Open `https://<host>.<tailnet>.ts.net:8443`, log in with `NOD_AUTH_TOKEN` (see `just secrets-edit <host> nod`), connect **ChatGPT** (paste the callback URL when the browser ends on a dead page), connect Telegram |

The first Nod start builds its images inside Colima (long, one-off); watch
`~/Library/Logs/nod-up.log`.

## 6. Acceptance tests (mini)

- [ ] Reboot twice (`sudo reboot`): auto-login happens, `tailscale status` online, T3 reachable from
      the MacBook, Nod UI loads, `launchctl print gui/$(id -u)/com.dotfiles.nod-up` last exit 0.
- [ ] Pull the power plug while Nod is working; after it is back: same checks, `docker compose ps`
      healthy (`cd ~/.local/share/nod/src/deployment/self-host`), Postgres fine.
- [ ] `pkill -9 -f limactl`: Colima comes back within a minute (KeepAlive + throttle).
- [ ] Sleep/wake (`pmset sleepnow` via SSH, wake via Wake-on-LAN or keyboard): services recover.
- [ ] Nod sandbox: from Nod's workspace no access to LAN addresses / 169.254.169.254, internet OK.
- [ ] Measure Colima memory under real use; lower `memory` in `nix/features/nod.nix` if possible.
- [ ] `just deploy <host>` round trip from the MacBook over Tailscale.
- [ ] macOS minor update installed by hand: everything comes back.

## Day 2

| Task | How |
|---|---|
| Change config | edit, commit, push, `just deploy <host>` |
| Update all inputs | `just nix-update` (MacBook: runs in the lab VM), check with `just nix-check`, commit, deploy |
| Bump Nod | `nodVersion`/`nodRevision`/`hash` at the top of `nix/features/nod.nix`; `nod-up` backs up, then builds; downgrades are refused |
| Bump T3 Code | the pin at the top of `nix/features/t3-server.nix` |
| Roll back | on the mini: `sudo darwin-rebuild --rollback` (Nod refuses to start an older version on migrated data — restore a backup instead) |
| Stable channel bump | when `nixpkgs-26.11-darwin`, `nix-darwin-26.11` and `release-26.11` exist: change the three `*-stable` inputs in `nix/flake.nix` |

## Troubleshooting

| Symptom | Look at / do |
|---|---|
| Deploy hangs at sudo | the host has not applied the server role yet — run bootstrap on it |
| SSH over the tailnet refused | Tailscale ACL `ssh` rule for tagged devices; LAN SSH still works |
| tailscaled not running after a switch | the `com.dotfiles.tailscale-prefs` daemon reloads it within a minute; `sudo launchctl bootstrap system /Library/LaunchDaemons/com.tailscale.tailscaled.plist` |
| Nod down | `~/Library/Logs/nod-up.log`, `colima status`, `~/Library/Logs/colima-default.log`; stuck VM after a macOS update: `colima stop -f && colima start` |
| T3 not reachable | `~/.local/bin/t3 service status`, `~/.t3/userdata/logs/boot-service.log`, `tailscale serve status` |
| clauth not rotating | `~/Library/Logs/clauth-daemon.log`; on servers Home Manager owns the agent (don't run `just clauth-daemon`) |
| First switch: "Unexpected files in /etc" | move the listed files to `*.before-nix-darwin` and re-run bootstrap |

Logs live in `~/Library/Logs/` (`nod-up`, `nod-backup`, `colima-default`, `clauth-daemon`,
`t3-install`, `agent-browser-install`, `fleet-deploy`).
