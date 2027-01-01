# Nix Fleet + Mac mini Server — Design

**Status:** implemented and lab-verified (2026-11-27); first hardware run pending · **Branch:** `feat/nix-server-migration`
**Supersedes:** the Determinate-based parts of `2026-05-27-nix-darwin-foundation-design.md`
**Evidence & decisions:** `_planning/nix-research/findings-2026-11-27.md` (research §1–§12 + decisions log)

## 1. Intent

The dotfiles repo moves from Homebrew + GNU Stow to nix-darwin + home-manager. The first real
target is **not** the daily-driver MacBook (`pikachu`) but a new **headless Apple Silicon Mac mini
(24 GB RAM)** that runs 24/7 as a home agent server. Several minis must be provisionable from the
same repo, each with a name, role and feature set the user chooses. The workstation follows once the
mini works end to end.

Workloads on the mini: **T3 Code** (headless `t3` server, driven from the MacBook desktop app and
the iPhone app), **Nod by n8n** (personal agent with its own sandboxed computer/browser — not n8n),
an **AI-agent browser** for the user's own agents, and later **bots** (runtimes only for now).

## 2. Goals, non-goals, anti-goals

**Goals**
- One flake, many machines: host registry → role → features → optional per-host overrides.
- A fresh Mac mini goes from "macOS setup done" to "serving T3 + Nod over Tailscale" with one
  bootstrap command plus a short, documented list of sign-ins.
- Unattended 24/7 operation: restart after power loss, no sleep, no surprise macOS upgrades,
  services supervised and restarted.
- Remote management: `just deploy host=<name>` from the MacBook over SSH/Tailscale.
- Reproducible and testable: `flake.lock` committed, every host evaluates in CI-style checks, the
  server role is applied for real in a macOS VM before it touches hardware.

**Non-goals (this milestone)**
- Applying anything to `pikachu`. Its registry entry must keep evaluating, nothing more.
- Full package migration of the workstation (Spec 2) and Stow removal on the workstation (Spec 3).
- Docker image rework (`_images/`), backup target, bots, monitoring.

**Anti-goals (failure even if it "works")**
- Secrets in plain text in the repo, or any credential in a commit/PR/agent prompt.
- A server that needs a human after a power cut (FileVault off + auto-login is the chosen trade-off).
- Changes that break the current Homebrew/Stow workstation setup (zsh, git, tmux, nvim must keep
  working on `pikachu` exactly as today).
- Imperative drift: anything a rebuild cannot reproduce must be an explicit, documented runbook step.

## 3. Constraints

- macOS 26 Tahoe / 27, Apple Silicon only (`aarch64-darwin`).
- **Nix:** official installer `NixOS/nix-installer` (`install --enable-flakes`); nix-darwin manages
  Nix (`nix.enable = true`). Encryption of the Nix volume is automatic and follows FileVault.
- **Channels:** servers on stable (`nixpkgs-26.05-darwin`, `nix-darwin-26.05`, HM `release-26.05`;
  bump to 26.11 once all three branches exist), workstation on unstable (`nixpkgs-unstable`,
  nix-darwin `master`, HM `master`). Modules must therefore work on **both** versions; master-only
  options are forbidden in shared/server code.
- Fast-moving AI CLIs (claude-code, codex, agent-browser) come from `pkgsUnstable` even on servers.
- **Nix code never reads files outside `nix/`** (path flakes copy only `nix/`). Runtime references
  to the checkout use the absolute string `config.my.dotfiles.path` (default `~/.dotfiles`).
- The canonical checkout on every machine is `~/.dotfiles` (a git clone).
- Lab testing: Tart macOS VMs (max two running at once — Apple limit), no nested virtualisation on
  the M1 host (Colima/Nod cannot run in the lab).

## 4. Approaches considered

| Topic | Chosen | Rejected (why) |
|---|---|---|
| Host naming | TOML registry `nix/hosts/hosts.toml`, one config per host | one config per role + imperative name (no per-host secrets/overrides, no auto-select); impure env/host file (not reviewable, breaks CI) |
| Flake structure | hand-rolled `mkDarwin` + roles + feature modules | snowfall (unmaintained), den/flake-parts frameworks (extra mental model) |
| Installer | official NixOS installer, nix-darwin manages Nix | Determinate (forced encryption broke VMs, `nix.enable = false`), Lix (fork) |
| Nod runtime | Colima (vz) via HM `services.colima` | Docker Desktop (GUI, not declarative), OrbStack (closed, licence, macOS 27 crashes), Lima DIY (later fallback), Podman/apple-container (unsupported) |
| Remote access | Tailscale (tailscaled daemon on minis) + UniFi WireGuard break-glass | NetBird (Apple client bugs), UniFi only (no mesh with VPS) |
| Secrets | sops-nix, age keys (admin + host SSH key) | agenix (no env templates), local-only files (no backup) |
| Configs on the mini | HM `mkOutOfStoreSymlink` to `~/.dotfiles/<pkg>/…` | Stow on the mini (two link systems), store copies (no live editing) |

## 5. Architecture

### 5.1 Layout

```
nix/
  flake.nix              inputs (stable + unstable sets, sops-nix), outputs
  flake.lock             committed
  hosts/hosts.toml       host registry (source of truth for names/roles/features)
  hosts/<name>.nix       optional per-host overrides (imported if present)
  lib/default.nix        registry parsing + validation, channel table
  lib/mkDarwin.nix       builds one darwinSystem from a normalised host
  lib/unfree.nix         allowlist for unfree packages
  roles/base.nix         every host
  roles/server.nix       headless 24/7 hosts
  roles/workstation.nix  daily drivers (minimal until Spec 2/3)
  features/<name>.nix    opt-in bundles (packages + services + settings), per host
  modules/darwin/…       system modules used by roles/features
  modules/home/…         home-manager modules
  packages/*.nix         shared package lists: { pkgs, pkgsUnstable, lib } -> [ drv ]
  pkgs/                  overlay with local packages (`pkgs/<name>/default.nix`)
  secrets/<host>/<group>.yaml   sops-encrypted, one file per secret group
  keys/                  public keys (admin age recipients, SSH authorized keys)
```

### 5.2 Host registry

```toml
[mini-01]
role = "server"                 # "server" | "workstation"
user = "nico"                   # macOS short name of the admin account
computerName = "Mac mini 01"    # optional, default = table name
features = ["t3-server", "nod", "ai-browser"]
sshHost = "mini-01"             # optional, how `just deploy` reaches it (default = name)
channel = "stable"              # optional, default by role (server=stable, workstation=unstable)
vm = false                      # optional, lab VMs: skip NVRAM/hardware-only settings
age = "age1…"                   # filled by `just host-register`
tailscaleRoutes = ["192.168.1.0/24"]   # optional, subnet routes this host advertises
loginwindowText = "…"           # optional
```

Name rule: `^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$` (valid HostName, LocalHostName, flake attr, sops
alias, Tailscale name). `lib/default.nix` validates names, roles, features (file must exist) and
fails evaluation with a clear message.

### 5.3 Build pipeline

`lib/mkDarwin.nix` picks the channel set, then calls that set's `nix-darwin.lib.darwinSystem` with
`specialArgs = { inputs, self, host, pkgsUnstable, dotlib }` and modules:
`modules/darwin/options.nix` → `roles/base.nix` → `roles/<role>.nix` → HM darwin module →
sops-nix darwin module → `features/<f>.nix` for each feature → `hosts/<name>.nix` if present.
Home Manager gets the same args via `extraSpecialArgs`. `checks.aarch64-darwin.<host>` exposes each
system for `nix flake check`; `packages.aarch64-darwin.darwin-rebuild{,-stable}` pin the bootstrap
tool per channel; `lib.hosts` exposes the normalised registry to scripts (`nix eval --json`).

### 5.4 Roles

**base** (all hosts): Nix settings (flakes, `trusted-users = root @admin`, weekly GC 30 d, optimise,
no channels); identity from the registry (`networking.{hostName,localHostName,computerName}`,
NetBIOS); `system.primaryUser`, `users.users.<user>.home`; `system.stateVersion = 7`;
`system.configurationRevision` from the flake rev; `time.timeZone = "Europe/Berlin"`; startup
chime off (not on VMs); nix-darwin zsh with `enableGlobalCompInit = false` (zimfw owns compinit);
Nix profiles on the login PATH via `environment.systemPath` (`/etc/bashrc`, `/etc/zshenv`; path_helper
skips the symlinked `/etc/paths.d` entries nix-darwin would create); unfree allowlist; sops wiring; HM wiring
(`useGlobalPkgs`, `useUserPackages`, `backupFileExtension = "hm-backup"`, `home.stateVersion =
"26.05"`); `programs.ssh.knownHosts` for github.com.

**server**: power (`restartAfterPowerFailure`, `restartAfterFreeze`, `sleep.computer/harddisk =
"never"`, `wakeOnLan`, `pmset powernap 0 tcpkeepalive 1` via activation); Software Update (check,
download, critical + config data on; `AutomaticallyInstallMacOSUpdates = false`; system-domain
plist); `services.openssh` hardened (keys only, `AllowUsers <user>`, host keys generated) with
`authorizedKeys` from `nix/keys/`; login window (`GuestEnabled = false`, text); sudoers NOPASSWD for
`darwin-rebuild` only; `environment.enableAllTerminfo`; application firewall left off (Tailscale
grants + UniFi instead); `documentation.enable = false`; FileVault-off + auto-login **check that
warns** (never fails); HM: `targets.darwin.copyApps/linkApps` off (no GUI apps; avoids the SSH App
Management abort); server package set; dotfiles links for CLI configs; Tailscale (always on servers).

**workstation** (minimal now): Touch ID + Apple Watch + `reattach` for sudo, adoption of the
script-written `/etc/pam.d/sudo_local` via `knownSha256Hashes`; Dark Mode. Everything else from the
decisions log (macOS defaults, Dock, fonts, AeroSpace, firewall, Homebrew casks) lands with Spec 2/3.

### 5.5 Features (server milestone)

- `t3-server` — installs the **nightly** `t3` CLI pinned to a version via the official installer
  (idempotent HM activation), runs it as T3's own background service (`t3 service install`,
  LaunchAgent, needs the auto-login session), publishes it via Tailscale Serve HTTPS on 443.
  Claude Code + Codex from `pkgsUnstable`. T3 Code manages the Claude accounts itself (one Claude
  home per provider, each with its own login) — **no clauth on servers** (decided 2026-11-27).
- `nod` — Colima VM (vz, docker runtime, 4 CPU / **8 GB** / 120 GB, only the Nod folder mounted
  read-only, `log-driver local`), Nod self-host stack from a pinned `nod-v*` tag synced to
  `~/.local/share/nod/src`, `.env` from sops (`nod` group) plus a runtime env file with
  `NOD_PUBLIC_URL` derived from `tailscale status`, a `nod-up` watchdog agent (waits for/wakes
  dockerd, builds on version change, `compose up --wait`, heals the lost port forward), Tailscale
  Serve HTTPS on 8443, nightly local `backup.sh` (keep 7). Nod idles until its secrets exist.
- `ai-browser` — `agent-browser` (pkgsUnstable) + its Chrome-for-Testing download, profiles under
  `~/.local/share/agent-browser`; headless only.
- Tailscale lives in the server role: nixpkgs `tailscaled` LaunchDaemon with `KeepAlive`, a guard
  for nix-darwin #1688, declarative prefs (`--ssh`, exit node, routes from the registry) applied
  idempotently, headless enrollment from sops (`tailscale` group, optional) else one interactive
  `tailscale up` documented in the runbook.

### 5.6 Home Manager on servers

`modules/home/` provides: package lists (`packages/*.nix`, nixpkgs names mapped from the Brewfiles
for the server cut), and `dotfiles.nix` — an explicit table that links the Stow packages' files into
`$HOME` with `mkOutOfStoreSymlink "${my.dotfiles.path}/<pkg>/<path>"` (directories linked whole,
like Stow folding). Copy-based configs (`claude`, `t3`) stay imperative runbook steps
(`_install/*.sh`). The zsh config gets guards so it works without Homebrew (and unchanged with it).

### 5.7 Secrets

`.sops.yaml` (repo root) is **generated** from the registry: every `nix/secrets/<host>/*.yaml` is
encrypted to the admin age recipients (`nix/keys/admins.age`) plus the host's age key (derived from
its SSH host key). A feature uses a secret group only if `nix/secrets/<host>/<group>.yaml` exists
(`dotlib.hasSecret`), so first switches work before any secret exists. Groups: `tailscale`
(`authkey`), `nod` (`env` — the full `.env` content). sops decrypts via the host SSH key.

### 5.8 Lifecycle

1. Workstation: `just host-add name=… role=server user=… features=…` → commit, push.
2. Mini: `bootstrap-nix.sh <name>` — Command Line Tools, clone `~/.dotfiles`, official Nix installer,
   move installer-owned `/etc` files aside, first `darwin-rebuild switch` (pinned per channel), print
   the host's age key and next steps.
3. Workstation: `just host-register <name>` (keyscan → age → registry → `.sops.yaml` →
   `sops updatekeys`), `just nod-secrets <name>`, optional Tailscale auth key → commit, push,
   `just deploy <name>`.
4. Mini, once: auto-login (System Settings), sign-ins (Tailscale if no auth key, Claude per T3 home, Codex,
   T3 pairing, Nod ChatGPT + Telegram), `_install/{claude,t3}.sh`.
5. Acceptance tests (§7).

### 5.9 Tooling

`just`/`make` (kept in sync): `nix-build`, `nix-switch`, `nix-check`, `nix-fmt`, `nix-update`,
`host-add`, `host-register`, `deploy`, `secrets-init`, `secrets-edit`, `nod-secrets`, `lab-*`
wrappers. All targets operate on the checkout they are run from (no hard-coded `~/.dotfiles`).

## 6. Testing

- `_test/nix-eval.sh eval` (Lima Linux VM): instantiates every host's system derivation — fast,
  catches option/type/package errors. Runs from any worktree under `$HOME`.
- `_test/nix-lab.sh` (Tart macOS VM with the official installer): real `darwin-rebuild switch` of
  `lab-mini` (role server, same features as a mini) **over SSH**, plus assertions: hostname,
  sshd config, power settings, sudoers, PATH for `sh -lc`, packages, dotfile links, `zsh -lic exit`,
  launchd jobs loaded (tailscaled, T3, colima/nod defined), second switch is a no-op, rollback.
- `nix flake check` via `checks.aarch64-darwin.*`.

## 7. Acceptance on real hardware (runbook)

Reboot ×2, power loss during Nod writes, `kill -9` of Colima's host agent, sleep/wake, macOS minor
update, Tailscale Serve (Host/WebSocket/SSE) for T3 and Nod, Nod firewall sidecar (no LAN/metadata,
internet OK), measured Colima memory (lower from 8 GB if possible), `just deploy` round trip.

## 8. Left to the builder

Exact nixpkgs attribute names, option spellings per channel, script internals, log paths, and
anything not decided above — choose the simplest thing that works on **both** channels and document
it in `nix/AGENTS.md`.
