# Mac mini server — setup runbook

From "new Mac mini in the box" to "T3 Code + Nod reachable over Tailscale". The design behind it:
`docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md`; the flake: `nix/AGENTS.md`.

Conventions below: `<host>` is the name you choose, `<user>` the macOS short name of the admin
account (`admin` on the servers). Server names follow `mini-<chip>-<memory>-<nn>`, so the name says
what the machine is: `mini-m5pro-24g-01` is the first Mac mini with an M5 Pro and 24 GB. Commands marked **MacBook** run in your dotfiles checkout,
commands marked **mini** run on the Mac mini.

## 0. Once per fleet (MacBook)

1. Enable MagicDNS and HTTPS certificates in the **Tailscale admin console**. Prefer tagged minis
   (for example `tag:server`) so node keys do not expire. Give your admin devices network access
   to TCP port 22 on that tag. OpenSSH handles login with the fleet key. Create a reusable,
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

Deploys apply **pushed, signed** commits from a key in `nix/keys/gpg/deploy-signers.asc` (your
MacBook's commit-signing key). Merge locally because GitHub signs web UI merges with its own key.
Once a commit is active, you can deploy that commit again or one of its descendants.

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

`just deploy` refuses unpushed commits and offers `~/.ssh/id_ed25519_fleet`. On the mini it
fast-forwards `~/.dotfiles` for the linked configs. It then runs the passwordless
`sudo fleet-apply <your HEAD>` in tmux, where the switch can finish if SSH drops.
It streams `~/Library/Logs/fleet-deploy.log`.

`fleet-apply` checks the revision in the running system's `darwin-version.json` against the
complete history fetched from origin. A bootstrap built with a path flake has no revision.
Its first deploy must contain the ancestry guard. After a failed switch, the next attempt
checks the generation that actually became active. Repeating the active revision skips the
switch when the boot profile already agrees with it.

Once OpenSSH works over the tailnet, run `just deploy <host>` or set `sshHost` to the mini's
MagicDNS name in the registry.

## 5. Sign-ins (mini, via `ssh <user>@<host>` or Screen Sharing)

Prefer a **Screen Sharing** session for the Claude/Codex sign-ins: the services read the
login Keychain of the auto-login session, which is unlocked there (over SSH, Claude Code falls
back to a credentials file instead).

| What | How |
|---|---|
| Tailscale (if no auth key was stored) | Run `sudo tailscale up` and open the URL. The daemon applies the exit node and routes after login. |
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

### OpenSSH over Tailscale

The recovery daemon switches off the built-in Tailscale SSH server once port 22 on the mini's
tailnet IPv4 address presents the macOS SSH host key. It checks sshd's listener and allowed user.
It defers the switch if the application firewall is on, PF has block or redirect rules, or the
checks fail. If you use custom filtering, keep access to the console or LAN until you have tested
an OpenSSH login from an allowed tailnet peer.

Read the fingerprint from the mini's console or a trusted LAN SSH session.

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

On the MacBook, an old Tailscale SSH host key may cause a host-key mismatch. After confirming
the new fingerprint by LAN or console, remove the old entry for the name or address reported
by SSH and reconnect.

```bash
ssh-keygen -R <name-or-address>
ssh -o HostKeyAlgorithms=ssh-ed25519 -i ~/.ssh/id_ed25519_fleet <user>@<name-or-address>
```

Compare the displayed fingerprint with the mini before accepting it. Use the same name or
address that `just deploy` uses.

Screen access from a browser is optional and installed by hand: [UniFi Remote](unifi-remote.md).

## 6. Acceptance tests (mini)

- [ ] Reboot twice (`sudo reboot`): auto-login happens, `tailscale status` online, T3 reachable from
      the MacBook, Nod UI loads, `launchctl print gui/$(id -u)/com.dotfiles.nod-up` last exit 0.
- [ ] Pull the power plug while Nod is working; after it is back: same checks, `docker compose ps`
      healthy (`cd ~/.local/share/nod/src/deployment/self-host`), Postgres fine.
- [ ] `pkill -9 -f limactl`: Colima comes back within a minute (KeepAlive + throttle).
- [ ] Sleep/wake (`pmset sleepnow` via SSH, wake via Wake-on-LAN or keyboard): services recover.
- [ ] Nod sandbox: from Nod's workspace no access to LAN addresses / 169.254.169.254, internet OK.
- [ ] Measure Colima memory under real use; lower `memory` in `nix/features/nod.nix` if possible.
- [ ] An OpenSSH login and `just deploy <host>` over the tailnet from the MacBook. Check the
      host key against the console and use a peer allowed to reach TCP port 22.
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
| Roll back | On the mini run `sudo -k /run/current-system/sw/bin/darwin-rebuild --rollback`. It prompts for the admin password. Nod refuses to start an older version on migrated data. Restore a backup to roll Nod back. |
| Stable channel bump | when `nixpkgs-26.11-darwin`, `nix-darwin-26.11` and `release-26.11` exist: change the three `*-stable` inputs in `nix/flake.nix` |

## Troubleshooting

After a rollback, run `darwin-version --configuration-revision` on the mini. The next deploy
uses the restored commit as its base. If the restored generation predates the ancestry guard,
use a password-protected switch to reinstall the guard before resuming automated deploys.
If a branch rewrite removed the active commit from origin, restore that history or use a
password-protected switch to a trusted pushed commit.

```bash
sudo -k /run/current-system/sw/bin/darwin-rebuild switch \
  --flake 'github:snics/dotfiles/<trusted-commit>?dir=nix#<host>'
```

The Tailscale recovery job runs every minute. It resumes a stopped, logged-in node with
its saved settings and gives a failing enrollment key 15 minutes between attempts.
Replacing the key allows the next run to try it straight away.

The Nod watchdog gives Docker up to ten minutes per run. It restarts Colima after two failed
or timed-out VM status checks against the same LaunchAgent process. With the five-minute
schedule, recovery starts about 25 minutes after the first watchdog run that finds Docker down.
Allow up to five minutes for that first run, plus up to about 90 seconds to stop and restart
Colima. If the graceful stop hangs, the watchdog force-stops the VM through Lima.
Recovery attempts are at least 30 minutes apart. The VM and Nod still need time to start.

Run `nod-backup-status` on the mini or `ssh <user>@<host> nod-backup-status` from the MacBook.
Interactive SSH logins also warn about missing or stale backups and failed runs. Backups are due
within 48 hours of the first activation with Nod secrets. Existing deployments with no usable
backup and failed or interrupted runs warn immediately. The backups are under `~/Backups/nod`.

| Symptom | Look at / do |
|---|---|
| Deploy fails at sudo | the host has not applied the server role yet — run bootstrap on it |
| `fleet-apply` refuses the commit | Check the active revision, push a descendant, and verify its deploy signature with `git log --show-signature -1`. |
| SSH over the tailnet refused | Use LAN or console access to check Remote Login, the sshd listen address, `AllowUsers`, and firewall rules. Check TCP port 22 access for the client in the tailnet's network policy. |
| tailscaled not running after a switch | the `com.dotfiles.tailscale-prefs` daemon reloads it within a minute; `sudo launchctl bootstrap system /Library/LaunchDaemons/com.tailscale.tailscaled.plist` |
| Nod down | Check `~/Library/Logs/nod-up.log`, `colima status`, and `~/Library/Logs/colima-default.log`. |
| Nod backup warning | Run `nod-backup-status` and read `~/Library/Logs/nod-backup.log`. Fix the failed run and confirm that the next backup finishes. |
| T3 not reachable | `~/.local/bin/t3 service status`, `~/.t3/userdata/logs/boot-service.log`, `tailscale serve status`, `~/Library/Logs/t3-tailscale-serve.log` (the agent that publishes T3 on 443) |
| First switch: "Unexpected files in /etc" | move the listed files to `*.before-nix-darwin` and re-run bootstrap |

Logs live in `~/Library/Logs/` (`nod-up`, `nod-backup`, `colima-default`, `t3-install`,
`t3-tailscale-serve`, `agent-browser-install`, `fleet-deploy`) and, for the Tailscale preferences
daemon, in `/var/log/dotfiles-tailscale-prefs.log`.
