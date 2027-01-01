# nix/ — Agent Instructions

nix-darwin + home-manager fleet. One flake, many Macs: **host registry → role → features →
optional per-host overrides.** Design: `docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md`.
Decisions and research: `_planning/nix-research/findings-2026-11-27.md`.

## Layout

| Path | Purpose |
|---|---|
| `flake.nix` | Inputs (stable + unstable sets, sops-nix) and outputs (`darwinConfigurations`, `checks`, `lib.hosts`, pinned `darwin-rebuild{,-stable}`, `formatter`) |
| `hosts/hosts.toml` | **Host registry** — names, roles, users, features. Validated by `lib/default.nix` |
| `hosts/<name>.nix` | Optional per-host overrides (imported if the file exists): the dotfile-link opt-in, App Store apps (`homebrew.masApps`) |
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
| `images/` | The Docker image's tool environment (`packages.<linux>.devenv-env`) and what it leaves out |
| `keys/` | Public keys only: `admins.age` (sops admins), `ssh/<user>/*.pub` (authorized on servers), `gpg/deploy-signers.asc` (who may sign a deploy) |

## Rules

- **Both channels.** Servers evaluate against nix-darwin `nix-darwin-26.05` + HM `release-26.05`,
  workstations against `master`. Anything under `roles/base.nix`, `roles/server.nix`,
  `modules/*/base/`, `modules/*/server/`, `features/`, `packages/` must work on 26.05 — no
  master-only options there. (`packages/workstation-*.nix` and the workstation features only
  ever evaluate on unstable.)
- **Servers only run pushed, signed commits.** `just deploy` runs `sudo fleet-apply <commit>`,
  which checks for a commit on origin signed by a key in `keys/gpg/deploy-signers.asc`. It
  accepts the running generation's revision or a descendant. Keep
  `modules/darwin/server/fleet-apply.sh` in the source tree so new path-flake installs can
  recognize a guarded first deploy. Merge locally because GitHub signs web UI merges with
  its own key. Rollbacks require password-protected `sudo darwin-rebuild --rollback`.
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
  `postActivation` script names run in nix-darwin; anything else is silently ignored (the one
  exception here: `setup-homebrew`, which nix-homebrew splices into the Homebrew step). Activation runs
  under `set -e`: a refused `defaults write` aborts everything after it — never write domains that
  need Full Disk Access (Safari, Mail, `universalaccess`) on servers. nix-darwin runs **shellcheck
  over the generated activate script at build time**, so activation snippets must be shellcheck-clean
  (quote expansions, no word splitting tricks).
- **Dotfile links on workstations** (`modules/home/base/dotfiles.nix`, runbook
  `_docs/workstation-cutover.md`). GNU Stow owns them until `just stow-to-hm` sets
  `manageLinks = true` in `hosts/<host>.nix`, switches and verifies (`just hm-to-stow` goes back;
  both keep a recovery journal in `~/.local/state/stow-to-hm/`, closed only once the run's own
  `darwin-rebuild switch` exited 0, the links verify and `/run/current-system` is the system it
  built — an already active system proves nothing — and run one at a time under a kernel lock
  (flock on `run.lock`) that the run's switch keeps even when the script is killed).
  Change the opt-in only with those two. The read-only guard `modules/home/base/dotfiles-guard.sh` must stay the first step of every
  workstation activation — nix-darwin `preActivation` (`lib.mkBefore`,
  `modules/darwin/workstation/dotfiles-guard.nix`) and Home Manager's `dotfilesGuard` entry — so
  never add a writing step before it (before `writeBoundary` everything must be read-only). Servers
  do not reference it: a change here must leave `lab-mini`'s system drvPath unchanged.
- **App Store apps are per host** (`homebrew.masApps` in `hosts/<host>.nix`): they need the Apple ID
  that owns them, and activation fails without it — never in `modules/darwin/workstation/`.
- **nix-homebrew Macs** (`/opt/homebrew/.managed_by_nix_darwin`): `homebrew.nix` is the Brewfile;
  the split `brew/Brewfile.*` are for Homebrew-only Macs. zsh, `update brew` and the just/make
  targets follow that (`_lib/nix-guard.sh`, `brew/AGENTS.md`). Before `onActivation.cleanup =
  "uninstall"`, see the cutover runbook (tart, hard-coded `/opt/homebrew` paths).
- **Rex replaced Ghostty, herdr and clauth (2026-12-15).** Workstations get the `rex-app` cask
  (no `ghostty`), Rex.app in the Dock and the `.config/rex` link (shared table — servers read it
  too). Servers have no Homebrew, so the minis get Rex.app from `features/rex.nix`: a pinned DMG
  (`fetchurl`) installed into `~/Applications` by a login agent, Sparkle updates off — bump
  `version`/`build`/`hash` there to update. nixpkgs has no Rex; the vendor flake
  (`pkgs.superlogical.com/rex/nix/<channel>.tar.gz`) is Linux-only. Details, imperative
  follow-ups (`just rex-setup`, `just rex-settings`) and open ideas: `rex/AGENTS.md`.
- **Agents never switch `pikachu`** (the daily-driver MacBook). Its owner runs the switches by
  hand, following `_docs/workstation-cutover.md`; everything else is tested in the lab.
- Format with nixfmt (`just nix-fmt`). Commit scope `nix` (gitmoji + Conventional Commits).

## Testing (no Nix needed on the host)

| Command | What it does |
|---|---|
| `just nix-check` (`_test/nix-eval.sh eval`) | Instantiates every host's system in a persistent Lima Linux VM (mounts `$HOME` read-only — works from any worktree). Catches option/type/package errors |
| `just nix-fmt` (`_test/nix-eval.sh fmt [--check]`) | nixfmt via the eval VM, writes results back |
| `just lab-up` / `lab-snapshot` / `lab-reset` | Tart macOS VM "fresh Mac + official Nix installer" (Homebrew from the image is removed) |
| `just lab-switch [host]` | Real `darwin-rebuild switch` over SSH (default `lab-mini`) |
| `just lab-verify [host]` | Sources `_test/lab-checks/*.sh` (helpers `check`, `check_not`, `check_user`, `skip`) |
| `_test/nix-lab.sh stow-rehearsal [host] [--rollback] [--fold] [--fail-switch] [--fail-takeover] [--kill-switch] [--fail-rerun]` | pikachu's cutover on `lab-workstation` (`NIX_LAB_VM=nix-lab-ws`, after `reset`): Stow links, a switch that leaves them alone, a refused `manageLinks = true` switch that must change nothing, `stow-to-hm.sh` (switches itself), a plain switch after it; `--rollback` back again, compared link by link; `--fold` with `~/.config/btop` folded by Stow; `--fail-switch` breaks each direction's first switch (undo / switch pending, then the retry) |
| `just cutover-test` (`_test/cutover-test.sh`) | Offline: cutover/rollback/recovery journal, pending switches, the lock, Stow folds, the guard, nix-homebrew zsh/`update`/just guards, bootstrap's TOML host check — throwaway homes, fake nix/sudo/darwin-rebuild, real GNU Stow. Run with `bash` and `/bin/bash` (3.2) |
| `just nix-test` | All offline tests: `fleet-test`, `cutover-test`, server agents, Dock list sync |
| `just nix-update` | Updates `flake.lock` (local Nix, else in the lab VM). On a nix-darwin Mac `update nix` does lock + switch of `~/.dotfiles/nix` (host resolved first, `sudo /run/current-system/sw/bin/darwin-rebuild`, fails loudly) |

Limits: Apple allows two running macOS VMs at once; the M1 host has no nested virtualisation (Colima
cannot start in the lab — Nod checks cover configuration only).
