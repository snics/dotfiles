# Dotfiles — Claude Code Instructions

Project-specific instructions for Claude Code working on this dotfiles repository.

## Repository Structure

GNU Stow-managed dotfiles. Each top-level directory is a stow package that
symlinks into `$HOME` via `stow <package>` from the repo root.

```
_agents/     → Shared agent skills, linked into ~/.agents/skills by _install/ (not a stow package)
_docs/       → Documentation and screenshots (not a stow package)
_images/     → Docker build files: nvim/, devenv/, devenv-web/ (not a stow package)
_install/    → Setup scripts (not a stow package)
_lib/        → Shell helpers: platform.sh, nix-guard.sh (not a stow package)
_macOS/      → macOS system settings scripts (not a stow package)
_planning/   → Project planning docs (not a stow package)
asdf/        → asdf version manager plugins
brew/        → Split Brewfiles (Brewfile.00-taps … Brewfile.90-mas, not a stow package)
claude/      → ~/.claude/ (Claude Code user config, MCP servers)
clauth/      → ~/.clauth/ (multi-account manager for Claude Code; NOT stowed —
               copied like claude/settings.json, see clauth/AGENTS.md)
cursor/      → Cursor editor config
ghostty/     → ~/.config/ghostty/ (terminal emulator)
git/         → ~/.config/git/ + ~/.gitconfig
herdr/       → ~/.config/herdr/ (AI agent multiplexer)
hunk/        → ~/.config/hunk/ (review-first diff viewer)
k9s/         → ~/.config/k9s/ (Kubernetes TUI)
lazygit/     → ~/.config/lazygit/
nix/         → nix-darwin + home-manager fleet (flake, host registry, roles,
               features — NOT a stow package, see nix/AGENTS.md)
nvim/        → ~/.config/nvim/ (NeoVim)
obsidian/    → Obsidian vault structure
t3/          → ~/.t3/userdata/ settings overlays for T3 Code (NOT stowed —
               merged by _install/t3.sh, see t3/AGENTS.md)
tmux/        → ~/.config/tmux/
tuicr/       → ~/.config/tuicr/ (code-review TUI)
worktrunk/   → ~/.config/worktrunk/ (wt — git worktree manager)
zed/         → ~/.config/zed/ (Zed editor)
zsh/         → Zsh shell config (conf.d/, functions/, themes/)
```

## General Rules

- **Language**: English for all commits, comments, and documentation
- **Commits**: [Conventional Commits](https://www.conventionalcommits.org/) with gitmoji prefix
  - Format: `<gitmoji> <type>(scope): <description>`
  - Scopes match package directories: `zsh`, `nvim`, `zed`, `brew`, `git`, etc.
- **Stow**: `~/.stow-global-ignore` handles .git, .DS_Store, README, LICENSE,
  AGENTS.md, CLAUDE.md. Package-specific ignores go in `.stow-local-ignore`.

## Package-Specific Instructions

Detailed rules live in each package's `AGENTS.md`:

| File | Scope |
|------|-------|
| `brew/AGENTS.md` | Brewfile changes and cross-package sync obligations |
| `zsh/AGENTS.md` | Zsh config structure, atuin stats maintenance |
| `nvim/AGENTS.md` | NeoVim config, keybindings, cross-sync with Zed |
| `zed/AGENTS.md` | Zed editor config, keybindings, cross-sync with NeoVim |
| `claude/AGENTS.md` | Claude Code settings.json copy/sync (not symlinked) |
| `clauth/AGENTS.md` | clauth profiles.toml copy/sync, guardrails, git pin |
| `t3/AGENTS.md` | T3 Code settings overlays, per-account Claude homes, Worktrunk interplay |
| `nix/AGENTS.md` | Nix fleet layout, both-channel rule, secrets gating, eval/lab testing |

## Justfile / Makefile Sync Rule

Both `justfile` and `Makefile` expose identical targets. When adding or modifying
a target, **always update both files**. The Justfile is the primary interface;
the Makefile is the universal fallback for environments without `just`.

Run `just --list` or `make help` to verify targets match after changes.

## Brew Package Management

The `brew/` directory is **not a stow package** — it contains split Brewfile
source files that are concatenated into `~/.Brewfile` at shell startup.

### How it works

1. `zsh/conf.d/00-init.zsh` sets `HOMEBREW_BUNDLE_FILE=~/.Brewfile`
2. `zsh/conf.d/15-brew.zsh` regenerates `~/.Brewfile` from `brew/Brewfile.*`
   when any source file is newer (runs on every new shell, fast no-op otherwise)
3. All `brew bundle` commands work without `--file` flags

On **nix-homebrew Macs** (`/opt/homebrew/.managed_by_nix_darwin` — nix-darwin workstations such as
pikachu after its first switch) the split Brewfiles are not in charge: nix-darwin installs what
`nix/modules/darwin/workstation/homebrew.nix` declares, `HOMEBREW_BUNDLE_FILE` is its Brewfile,
`update brew` only upgrades the declared packages, `just brew-check` reads nix-darwin's
Brewfile, and `just brew-install` / `brew-gen` / `brew-tap` / `brew-trust` / `install` / `update`
stop with a pointer (`_lib/nix-guard.sh`). See `brew/AGENTS.md`.

### Split files (13 categories, numeric prefix = load order)

Taps (`00`) must come first. **New CLI tools go to Nix first** (`nix/packages/*.nix`, the
workstation lists or a feature; `homebrew.{brews,casks}` in
`nix/modules/darwin/workstation/homebrew.nix` only when nixpkgs lacks them) — that is what
pikachu installs after its first switch. Mirror them in the matching category file while
Homebrew-only Macs exist.
See `brew/AGENTS.md` for the full file list and sync obligations.

### Key commands

| Command | Description |
|---------|-------------|
| `brew bundle` | Install all packages (uses `~/.Brewfile` automatically) |
| `brew bundle check` | Show missing packages |
| `brew bundle cleanup` | Show packages not in Brewfile |
| `just brew-install` | Regenerate + install |
| `just brew-dump` | Dump installed packages for comparison |

### Docker images

The `snic/devenv` Dockerfile builds `devenv-env` from the locked `nix/` flake
in a pinned Nix builder. Its Debian-based `snic/nvim` runtime copies the
runtime closure into `/nix/store`, exposes the toolset at `/opt/devenv`, and
adds zsh and the dotfile configuration.

Add shared CLI tools to the appropriate list in `nix/packages/`. The image
uses the shared and workstation lists for both Linux architectures, filtered
by platform availability and `nix/images/container-exclude.nix`. Define
image-specific additions in `nix/images/devenv-env.nix`. The public image's
nixpkgs import permits only the BSL-licensed HashiCorp CLIs.

## Nix-darwin Workstations: Stow → Home Manager

Workstations link their dotfiles with GNU Stow until the cutover; then Home Manager links the same
paths (`my.dotfiles.links`, `nix/modules/home/base/dotfiles.nix`). Runbook:
`_docs/workstation-cutover.md`; rules: `nix/AGENTS.md`.

| Command | Description |
|---|---|
| `just stow-to-hm [--dry-run]` | Stow → Home Manager in one go: opt-in, record, `stow -D`, switch (`sudo /run/current-system/sw/bin/darwin-rebuild` of `~/.dotfiles/nix`), verify |
| `just hm-to-stow [--restow]` | Back: replays the recorded Stow links exactly, switches, verifies |
| `just stow-to-hm --verify` | Checks the current side (and fails while a run is unfinished) |
| `update nix` | Host resolved first, then `nix/flake.lock` + the same switch; fails loudly |
| `just retire-font-casks` | Opt-in, after the switch: uninstalls the font casks the Nix fonts replace |
| `just cutover-test` / `just nix-test` | Offline tests (throwaway homes, fake switch); `_test/nix-lab.sh stow-rehearsal` in the Tart lab |

A failure or Ctrl-C before the switch puts everything back. A switch that did not get through
(failed, killed, or its activation never completed) leaves the run pending: the journal in
`~/.local/state/stow-to-hm/` stays, `--verify` fails, and the next run switches again — finishing
it (`just stow-to-hm`) or undoing it (`just hm-to-stow`). The read-only guard `nix/modules/home/base/dotfiles-guard.sh` opens every
workstation activation and refuses Stow links on Home Manager's paths, or a `manageLinks = false`
generation over Home Manager's links (a worktree without the committed opt-in). After the
cutover `just link`, `just unlink`, `just <package>` for a package Home Manager links a path of
(plus `just claude`) and `install.sh` stop with a pointer (`_lib/nix-guard.sh`); a package it
links nothing of (obsidian) still stows. Linux and Macs without nix-darwin are never guarded.

## Cargo Tool Management

Rust crates are inventoried in two places, and the split is a rule, not a
preference:

- **A Homebrew formula exists** → the crate belongs in `brew/Brewfile.*`
  (currently `cargo-binstall`, `cargo-edit`, `cargo-nextest`, `cargo-zigbuild`
  in `Brewfile.20-dev-tools`). Only then can
  `brew bundle cleanup` account for it.
- **No formula exists** → declare it in `_install/cargo-tools.list`, one crate
  per line, `crate@1.2.3` to pin. `_install/cargo-tools.sh` installs from that
  manifest via `cargo binstall` (prebuilt binary) and falls back to
  `cargo install` when no artifact matches.

Always run `brew info <crate>` before adding to the list — the manifest is for
the remainder, not the default.

`_install/rust.sh` installs **no** cargo tools; it only sets up rustup,
toolchains, and components. That separation exists because the old imperative
`cargo install` lines in it silently drifted — none of the three tools they
claimed to install were ever present.

| Command | Description |
|---------|-------------|
| `just cargo-tools` | Install missing crates from the manifest |
| `just cargo-tools-update` | Upgrade every unpinned crate |
| `just cargo-dump` | List installed crates for drift comparison |
| `update rust` | rustup update + cargo-tools update in one go |

## Keybindings Cheatsheet Sync Rule

A unified keybindings reference lives at `_docs/keybindings.md`. When adding,
removing, or changing keybindings in **any** tool config, **always update the
cheatsheet** to reflect the change. This applies to:

- `ghostty/.config/ghostty/config` — Ghostty keybindings
- `tmux/.config/tmux/tmux.conf` — Tmux bindings and popup launchers
- `nvim/.config/nvim/lua/config/keymaps.lua` — NeoVim keymaps
- `nvim/.config/nvim/lua/plugins/*.lua` — Plugin-specific keybindings
- `zed/.config/zed/keymap.json` — Zed keybindings
- `zsh/conf.d/50-keybindings.zsh` — Shell keybindings
- `zsh/conf.d/40-fzf.zsh` — FZF keybindings
- `k9s/.config/k9s/plugins.yaml` — K9s plugin shortcuts
- `nix/modules/darwin/workstation/aerospace.nix` — AeroSpace window-manager bindings

The cheatsheet groups shortcuts by tool and includes a cross-tool consistency
table at the bottom. Keep it in sync.

## Cross-Package Dependencies

Changes in one package often require updates in another. The `AGENTS.md` in
each package documents these dependencies. Key relationships:

- **`brew/Brewfile.*`** ↔ **`zsh/.config/atuin/config.toml`**: New CLI tools
  must be categorized for Atuin shell history stats. See `brew/AGENTS.md`.
  The split Brewfiles are concatenated into `~/.Brewfile` by `zsh/conf.d/15-brew.zsh`
  on shell startup, so `brew bundle` works without `--file`.
- **`nvim/`** ↔ **`zed/`**: Keybindings, LSP settings, and formatters should
  stay in sync. See `nvim/AGENTS.md` and `zed/AGENTS.md`.
