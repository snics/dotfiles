# Mac mini server — setup runbook

From "new Mac mini in the box" to "T3 Code + Nod reachable over Tailscale". The design behind it:
`docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md`; the flake: `nix/AGENTS.md`.

Conventions below: `<host>` is the name you choose, `<user>` the macOS short name of the admin
account (`admin` on the servers). Server names follow `mini-<chip>-<memory>-<nn>`, so the name says
what the machine is: `mini-m5pro-24g-01` is the first Mac mini with an M5 Pro and 24 GB. Commands marked **MacBook** run in your dotfiles checkout,
commands marked **mini** run on the Mac mini.

## 0. Once per fleet (MacBook)

1. **Tailscale admin console:** enable MagicDNS and HTTPS certificates. Prefer **tagged** minis
   (e.g. `tag:server`): tagged devices never hit node-key expiry, and you add an `ssh` ACL rule for
   them (the default `autogroup:self` rule does not cover tagged devices). Create a reusable,
   pre-approved auth key with that tag for `just tailscale-authkey`. If you enroll a mini
   interactively instead, **disable key expiry** for it in the admin console — otherwise it drops
   off the tailnet (SSH, T3, Nod) when the key expires.
2. **Fleet SSH key:** `just fleet-key` — creates `~/.ssh/id_ed25519_fleet` (asks for a passphrase)
   and adds the public key under `nix/keys/ssh/<your MacBook user>/`. A server only authorizes the
   keys in `nix/keys/ssh/<its user>/`, and only switches password SSH off once one exists there:
   when the server's user differs from yours (`admin`), copy the `.pub` into that directory too
   (`nix/keys/ssh/admin/` already holds the MacBook's key).
3. **sops admin key:** `just secrets-init` — creates `~/.config/sops/age/keys.txt` and adds its
   public key to `nix/keys/admins.age`. **Store the private key in 1Password** (it decrypts every
   server secret). `sops` and `age` come from Nix on a nix-darwin MacBook (`brew/Brewfile.60-security`
   before its first switch).
4. **Break-glass VPN (UniFi gateway, optional but recommended):** Settings → VPN → VPN Server →
   WireGuard; restrict the VPN zone to the minis' SSH and the gateway; import the client config on
   the MacBook/iPhone WireGuard app. It reaches the LAN even when Tailscale is down.
5. Commit and push (`git push`) — the minis pull the configuration from GitHub. Until this branch
   is merged, bootstrap and deploy track `feat/nix-server-migration`.

Deploys only apply commits that are **pushed and signed** by a key in
`nix/keys/gpg/deploy-signers.asc` (your MacBook's commit-signing key; every commit made there is
signed). Merges done in the GitHub web UI are signed by GitHub and are refused — merge locally.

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
   FileVault off). The auto-login session runs T3 Code and Colima after every power loss.
4. Quick hardware check in Terminal — the server role sets these, and a refusal would stop the
   first switch: `sudo systemsetup -getrestartpowerfailure -getrestartfreeze -getwakeonnetworkaccess`
   must print values (not "not supported").

## 3. Bootstrap (mini, in Terminal)

```bash
curl -fsSL https://raw.githubusercontent.com/snics/dotfiles/feat/nix-server-migration/_install/bootstrap-nix.sh \
  | bash -s -- <host> --branch feat/nix-server-migration
```

It installs the Command Line Tools, clones `~/.dotfiles`, installs Nix (official installer) and
runs the first `darwin-rebuild switch` (stable channel for servers). The first switch builds a few
things locally (e.g. the Claude Code package) — expect 10–20 minutes. At the end it prints the host's **age key**
and the next steps. Re-running it just switches again.

After this the mini has SSH (Remote Login) with your fleet key, never sleeps, restarts after a
power failure, downloads but does not install macOS upgrades, and runs tailscaled (logged out).

## 4. Secrets and first deploy (MacBook)

```bash
just host-register <host> <lan-ip-or-name>   # keyscan → age key into hosts.toml → .sops.yaml → updatekeys
just nod-secrets <host>                      # generates Nod's .env (+ optional Telegram bot token/user id)
just tailscale-authkey <host>                # optional: headless Tailscale enrollment (reads the key from stdin)
git add -A nix .sops.yaml && git commit -m "🔒 chore(nix): secrets for <host>" && git push
just deploy <host> <host>.local              # first deploy over the LAN (Bonjour name or IP)
```

`deploy` refuses unpushed commits and offers `~/.ssh/id_ed25519_fleet`. On the mini it
fast-forwards `~/.dotfiles` (the configs it links), then runs `sudo fleet-apply <your HEAD>` — the
only passwordless root command — in a detached tmux session (a Tailscale restart cannot kill it)
and streams `~/Library/Logs/fleet-deploy.log`. Once the mini is on the tailnet, plain
`just deploy <host>` works (or set `sshHost` in the registry).

## 5. Sign-ins (mini, via `ssh <user>@<host>` or Screen Sharing)

Prefer a **Screen Sharing** session for the Claude/Codex sign-ins: the services read the
login Keychain of the auto-login session, which is unlocked there (over SSH, Claude Code falls
back to a credentials file instead).

| What | How |
|---|---|
| Tailscale (if no auth key was stored) | `sudo tailscale up` → open the URL. SSH, exit node and routes are applied automatically afterwards |
| Claude Code inside T3 Code | T3 keeps one Claude home per account, each with its own login: `CLAUDE_CONFIG_DIR=~/.t3/userdata/providers/claudeAgent/<id>/home claude auth login` for each provider (`claudeAgent`, `claudeWork`; see `t3/AGENTS.md`) |
| Codex | `codex login --device-auth` |
| Claude Code settings / MCP servers | `bash ~/.dotfiles/_install/claude.sh` |
| T3 Code per-account homes and overlays | `bash ~/.dotfiles/_install/t3.sh` |
| T3 Code pairing | once the mini is on the tailnet: see the snippet below; scan/open the pairing link in the MacBook desktop app and the iPhone app |
| Nod | Open `https://<host>.<tailnet>.ts.net:8443`, log in with `NOD_AUTH_TOKEN` (see `just secrets-edit <host> nod`), connect **ChatGPT** (paste the callback URL when the browser ends on a dead page), connect Telegram |

T3 Code pairing (as `<user>` on the mini). A LaunchAgent keeps a persistent Tailscale Serve route
`https://<host>.<tailnet>.ts.net` → T3; the first request warms its certificate so `t3 pair` reuses
that route instead of trying to create its own:

```bash
dns_name=$(tailscale status --json --peers=false | jq -er '.Self.DNSName | rtrimstr(".")') &&
  curl -fsS --noproxy '*' --retry 5 --retry-all-errors --retry-max-time 60 --max-time 10 \
    "https://$dns_name/.well-known/t3/environment" >/dev/null &&
  ~/.local/bin/t3 pair --base-dir "$HOME/.t3" --tailscale --tailscale-serve-port 443
```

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
| Change config | edit, commit (signed — the default on the MacBook), push, `just deploy <host>` |
| After merging this branch | nothing extra: `deploy` switches the mini's `~/.dotfiles` to the branch you deploy from (e.g. `master`) |
| Signing key expiry | the deploy key `D525A868E8801ADC` expires **2027-07-28**; `fleet-apply` warns 60 days ahead. Extend it (`gpg --quick-set-expire`), re-export into `nix/keys/gpg/deploy-signers.asc`, commit, deploy — before it expires (afterwards only `sudo darwin-rebuild switch` on the mini itself helps) |
| Update all inputs | `just nix-update` (MacBook: runs in the lab VM), check with `just nix-check`, then build what evaluation cannot prove: `_test/nix-lab.sh build pikachu` and `_test/nix-lab.sh switch lab-mini` + `verify`; commit, deploy |
| Bump Nod | `nodVersion`/`nodRevision`/`hash` at the top of `nix/features/nod.nix`; `nod-up` backs up, then builds; downgrades are refused |
| Bump T3 Code | the pin at the top of `nix/features/t3-server.nix` |
| Roll back | on the mini: `sudo darwin-rebuild --rollback` (Nod refuses to start an older version on migrated data — restore a backup instead) |
| Stable channel bump | when `nixpkgs-26.11-darwin`, `nix-darwin-26.11` and `release-26.11` exist: change the three `*-stable` inputs in `nix/flake.nix` |

## Troubleshooting

| Symptom | Look at / do |
|---|---|
| Deploy fails at sudo | the host has not applied the server role yet — run bootstrap on it |
| `fleet-apply` refuses the commit | push it, and make sure it is signed by a key in `nix/keys/gpg/deploy-signers.asc` (`git log --show-signature -1`) |
| SSH over the tailnet refused | Tailscale ACL `ssh` rule for tagged devices; LAN SSH still works |
| tailscaled not running after a switch | the `com.dotfiles.tailscale-prefs` daemon reloads it within a minute; `sudo launchctl bootstrap system /Library/LaunchDaemons/com.tailscale.tailscaled.plist` |
| Nod down | `~/Library/Logs/nod-up.log`, `colima status`, `~/Library/Logs/colima-default.log`; stuck VM after a macOS update: `colima stop -f && colima start` |
| T3 not reachable | `~/.local/bin/t3 service status`, `~/.t3/userdata/logs/boot-service.log`, `tailscale serve status`, `~/Library/Logs/t3-tailscale-serve.log` (the agent that publishes T3 on 443) |
| First switch: "Unexpected files in /etc" | move the listed files to `*.before-nix-darwin` and re-run bootstrap |

Logs live in `~/Library/Logs/` (`nod-up`, `nod-backup`, `colima-default`, `t3-install`,
`t3-tailscale-serve`, `agent-browser-install`, `fleet-deploy`) and, for the Tailscale preferences
daemon, in `/var/log/dotfiles-tailscale-prefs.log`.
