# Nix Workstation Migration (Phase B) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the `workstation` role everything the user decided for their daily-driver MacBook (`pikachu`) — macOS defaults, Dock, fonts, AeroSpace, firewall, packages (Nix-first + Homebrew casks), Stow → Home Manager cutover tooling — plus a Nix-fed Docker devenv image, all verified on the `lab-workstation` Tart VM, **without touching pikachu**.

**Architecture:** Same fleet as Phase A (`docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md`, `nix/AGENTS.md`). Workstation modules live in `nix/modules/darwin/workstation/*.nix` and `nix/modules/home/workstation/*.nix` (auto-imported); optional bundles are `nix/features/<name>.nix`.

**Spec / decisions:** `_planning/nix-research/findings-2026-11-27.md` (decisions log + §8, §11), tables `_planning/nix-research/{macos-settings-part1,macos-settings-part2,macos-scripts-and-catalog}.md`, `_planning/TODO.md` Phase 3 (Spec 2/3).

## Global Constraints

- Workstations run the **unstable** channel (nix-darwin `master`, HM `master`): master-only options are allowed only under `modules/*/workstation/`, `roles/workstation.nix` and features used exclusively by workstations. Shared code must still evaluate on 26.05.
- **Never apply anything to pikachu** and never change its live state (`defaults write`, brew, stow) — pikachu keeps working with Homebrew + Stow until the user runs the cutover. Brewfiles, `_macOS/*.sh` and Stow packages stay in the repo and keep working.
- Test only with `_test/nix-eval.sh` (Lima, eval) — the coordinator runs `lab-workstation` in Tart (`NIX_LAB_VM=nix-lab-ws`).
- Activation must not abort on refused `defaults` writes (runs under `set -e`; Full-Disk-Access domains like `com.apple.universalaccess` → guarded postActivation writes, never `system.defaults.universalaccess.*`). nix-darwin shellchecks the activate script.
- English, gitmoji Conventional Commits, no Co-Authored-By; justfile/Makefile parity; shellcheck; nixfmt (`_test/nix-eval.sh fmt`).
- Do not edit root `CLAUDE.md` or `README.md` — report needed doc changes; the coordinator integrates them.

## Review Focus

- A first `darwin-rebuild switch` on pikachu over an existing Homebrew + Stow setup (file collisions, `/etc/pam.d/sudo_local`, existing `/opt/homebrew`, Dock wipe) — pinned by the cutover rehearsal on lab-workstation (W4) and nix-homebrew `autoMigrate` (W3).
- Settings re-applied on every switch must equal the user's decided values (decisions log), not the old script values.
- Activation over SSH without Full Disk Access must still finish (lab switches run over SSH).
- Keybinding collisions (Hyper/AeroSpace vs NeoVim/herdr/tmux/Ghostty/Zed) and the cheatsheet sync rule.
- Docker image: the old brew stage path must not be required anymore; image still contains the same CLI tools.

---

### W1: macOS defaults for workstations (Codex)
Files: `nix/modules/darwin/workstation/{ui,input,finder,system,security,activation}.nix`, `nix/modules/home/workstation/defaults.nix`, `_test/lab-checks/50-workstation-defaults.sh`. Implement every workstation row of the decisions log (appearance, transparency, tinting, reduce motion, widgets, click-to-show-desktop, screenshots, scrolling, three-finger drag + four-finger gestures, key repeat, Finder, trash, desktop drives, `~/Library` visible, battery %, screen lock delay unchanged, Software Update "download, ask before install", energy, login-window lost-and-found text from `host.loginwindowText` with a neutral default, FileVault-on warning), plus the "keep" rows of the research tables that are not superseded by a decision; drop everything the tables mark as obsolete/ineffective. `preActivation` closes System Settings; `postActivation` (`lib.mkAfter`) runs `activateSettings -u` as the user and restarts Finder only when its prefs changed.

### W2: Dock, fonts, AeroSpace, firewall (Opus)
Files: `nix/modules/darwin/workstation/{dock,fonts,aerospace,firewall}.nix`, `_docs/keybindings.md`, `_docs/raycast-hyper-key.md`, `_test/lab-checks/51-workstation-desktop.sh`. Dock fully declarative from `_macOS/dock-apps.sh` + `_macOS/dock.sh` (persistent-apps incl. spacers, persistent-others folders, behaviour, hot corners; final `killall Dock` after Homebrew installs apps) with a test that both lists stay in sync; fonts via `fonts.packages` replacing `brew/Brewfile.88-fonts`; AeroSpace via `services.aerospace` with the Hyper keymap from findings §11 and the required macOS settings; Raycast Hyper key documented as a manual step; firewall on + stealth.

### W3: Packages — Nix first, Homebrew for the rest (Codex)
Files: `nix/packages/workstation-*.nix` (+ shared lists if needed), `nix/modules/home/workstation/packages.nix`, `nix/modules/darwin/workstation/homebrew.nix`, `nix/features/{k8s,media,pentest,containers}.nix` (or similar groups), `nix/flake.nix` (inputs only: nix-homebrew + taps), `nix/hosts/{hosts.toml (pikachu features), lab-workstation.nix}`, `_test/lab-checks/52-workstation-packages.sh`. Map every formula in `brew/Brewfile.*` to nixpkgs (verify on unstable); casks, MAS apps and formulae without a nixpkgs package go to nix-homebrew + `homebrew.*` (`autoMigrate = true`, cleanup `"none"`). `lab-workstation.nix` keeps the lab light (a couple of small casks, no MAS).

### W4: Stow → Home Manager cutover tooling (Opus)
Files: `nix/modules/home/base/dotfiles.nix` (links for the GUI Stow packages, cutover switch), `nix/hosts/pikachu.nix`, `_install/stow-to-hm.sh`, `justfile` + `Makefile` (cutover/rollback targets), `zsh/functions/update.zsh` (nix target), `bootstrap.sh`, `_test/lab-checks/53-workstation-cutover.sh`, `_test/nix-lab.sh` (a `stow-rehearsal` subcommand). A rehearsable cutover: `stow -D` every package, enable Home Manager links for the host, switch, verify, documented rollback (`darwin-rebuild --rollback` + `stow`).

### W5: Nix-fed Docker devenv image (Codex)
Files: `nix/images/devenv-env.nix`, `_images/devenv/Dockerfile`, `_images/README.md`, `.github/workflows/*.yml`, `brew/docker-exclude` (or its Nix replacement). Hybrid design from findings §7: Debian images stay, only the devenv Homebrew stage becomes a `nixos/nix` builder stage building a `buildEnv` from the shared package lists (`lib.meta.availableOn` + a short container-exclude list). Validate by building the env for aarch64-linux in the eval VM.

### W6: Integration, lab rehearsal, reviews (coordinator)
Merge W1–W5, lock, `lab-workstation` fresh bootstrap + verify, cutover rehearsal, Codex + Opus whole-branch review, docs (`CLAUDE.md`, `nix/AGENTS.md`, `_docs/mac-mini-server.md`, a workstation cutover runbook), notify the user.
