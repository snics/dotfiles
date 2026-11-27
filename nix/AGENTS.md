# nix/ — Agent Instructions

nix-darwin + home-manager fleet. One flake, many Macs: **host registry → role → features →
optional per-host overrides.** Design: `docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md`.
Decisions and research: `_planning/nix-research/findings-2026-11-27.md`.

## Layout

| Path | Purpose |
|---|---|
| `flake.nix` | Inputs (stable + unstable sets, sops-nix) and outputs (`darwinConfigurations`, `checks`, `lib.hosts`, pinned `darwin-rebuild{,-stable}`, `formatter`) |
| `hosts/hosts.toml` | **Host registry** — names, roles, users, features. Validated by `lib/default.nix` |
| `hosts/<name>.nix` | Optional per-host overrides (imported if the file exists) |
| `lib/default.nix` | Registry parsing/validation, channel table |
| `lib/mkDarwin.nix` | Builds one darwinSystem; module order and specialArgs |
| `lib/dotlib.nix` | `importDir`, `hasSecret`, `secretFile` (passed to modules as `dotlib`) |
| `lib/unfree.nix` | Allowlist of unfree package names |
| `roles/{base,server,workstation}.nix` | Auto-import `modules/darwin/<role>/*.nix` and `modules/home/<role>/*.nix` |
| `features/<name>.nix` | Opt-in bundles per host (`features = [ … ]` in the registry) |
| `modules/darwin/…`, `modules/home/…` | System and Home Manager modules |
| `packages/*.nix` | Shared package lists `{ pkgs, pkgsUnstable, lib }: [ … ]` |
| `pkgs/<name>/default.nix` | Local packages, exposed as `pkgs.<name>` by the overlay in `pkgs/default.nix` |
| `secrets/<host>/<group>.yaml` | sops-encrypted secret groups (never plaintext) |
| `keys/` | Public keys only: `admins.age` (sops admins), `ssh/<user>/*.pub` (authorized on servers) |

## Rules

- **Both channels.** Servers evaluate against nix-darwin `nix-darwin-26.05` + HM `release-26.05`,
  workstations against `master`. Anything under `roles/base.nix`, `roles/server.nix`,
  `modules/*/base/`, `modules/*/server/`, `features/`, `packages/` must work on 26.05 — no
  master-only options there.
- **Nix never reads outside `nix/`.** Path flakes copy only this directory. Point at the checkout at
  runtime with `config.my.dotfiles.path` (absolute string, default `~/.dotfiles`).
- **Add, don't register.** New module → new file in the role directory. New feature → new
  `features/<name>.nix` + list it on the hosts that want it. Never hand-edit role files to add imports.
- **Module arguments:** `host` (normalised registry entry: `name role user system channel
  computerName features vm sshHost age tailscaleRoutes loginwindowText dotfilesPath`), `dotlib`,
  `pkgsUnstable`, `inputs`, `self`. Home Manager modules get the same via `extraSpecialArgs`, plus
  `osConfig`.
- **AI tooling from unstable.** `claude-code`, `codex`, `agent-browser` come from `pkgsUnstable` on
  every host; everything else from the host's channel.
- **Secrets are gated.** Use a secret group only when `dotlib.hasSecret host "<group>"` is true, so a
  new host's first switch works before `just host-register`. Secrets are decrypted with the host's
  SSH host key (`/etc/ssh/ssh_host_ed25519_key`).
- **Activation stays fast and offline-safe.** Downloads, builds and long-running work belong in
  launchd agents/daemons, not in activation scripts. Only `preActivation`, `extraActivation` and
  `postActivation` script names run in nix-darwin; anything else is silently ignored. Activation runs
  under `set -e`: a refused `defaults write` aborts everything after it — never write domains that
  need Full Disk Access (Safari, Mail, `universalaccess`) on servers. nix-darwin runs **shellcheck
  over the generated activate script at build time**, so activation snippets must be shellcheck-clean
  (quote expansions, no word splitting tricks).
- **Do not apply to `pikachu`** (the daily-driver MacBook) until the workstation migration starts.
- Format with nixfmt (`just nix-fmt`). Commit scope `nix` (gitmoji + Conventional Commits).

## Testing (no Nix needed on the host)

| Command | What it does |
|---|---|
| `just nix-check` (`_test/nix-eval.sh eval`) | Instantiates every host's system in a persistent Lima Linux VM (mounts `$HOME` read-only — works from any worktree). Catches option/type/package errors |
| `just nix-fmt` (`_test/nix-eval.sh fmt [--check]`) | nixfmt via the eval VM, writes results back |
| `just lab-up` / `lab-snapshot` / `lab-reset` | Tart macOS VM "fresh Mac + official Nix installer" (Homebrew from the image is removed) |
| `just lab-switch [host]` | Real `darwin-rebuild switch` over SSH (default `lab-mini`) |
| `just lab-verify [host]` | Sources `_test/lab-checks/*.sh` (helpers `check`, `check_not`, `check_user`, `skip`) |
| `just nix-update` | Updates `flake.lock` (local Nix, else in the lab VM) |

Limits: Apple allows two running macOS VMs at once; the M1 host has no nested virtualisation (Colima
cannot start in the lab — Nod checks cover configuration only).
