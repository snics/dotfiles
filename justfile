# Dotfiles — https://github.com/snics/dotfiles
# Usage: just <target>
# List all targets: just --list

set shell := ["bash", "-cu"]

DOTFILES := env_var("HOME") / ".dotfiles"

# Stops Homebrew + Stow steps where nix-darwin / Home Manager own the job (_lib/nix-guard.sh).
GUARD := justfile_directory() / "_lib" / "nix-guard.sh"

# Stow package lists (CLI = universal, GUI = macOS only)

CLI_PACKAGES := "zsh git nvim tmux lazygit k9s tuicr hunk worktrunk herdr claude"
GUI_PACKAGES := "ghostty zed cursor obsidian"
ALL_PACKAGES := CLI_PACKAGES + " " + GUI_PACKAGES

# ── Full Setup ──────────────────────────────────────────

# Full setup: brew + link + macos (macOS settings skipped on Linux)
all: install link
    @bash {{ GUARD }} macos "just all"
    @if [[ "$(uname -s)" == "Darwin" && "${CI:-}" != "true" ]]; then \
        echo "==> Applying macOS settings..."; \
        source {{ DOTFILES }}/_macOS/settings.sh; \
        source {{ DOTFILES }}/_macOS/dock.sh; \
        bash {{ DOTFILES }}/_macOS/touchid-sudo.sh; \
    elif [[ "$(uname -s)" != "Darwin" ]]; then \
        echo "==> Skipping macOS settings (not macOS)"; \
    else \
        echo "==> Skipping macOS settings (CI mode)"; \
    fi
    @echo "Done! Open a new shell to apply changes."

# ── Install ─────────────────────────────────────────────

# Install Homebrew and all packages from Brewfile
install:
    @bash {{ GUARD }} brew "just install"
    @echo "==> Installing Homebrew packages..."
    @if ! command -v brew &>/dev/null; then \
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; \
        if [[ -f "/opt/homebrew/bin/brew" ]]; then \
            eval "$(/opt/homebrew/bin/brew shellenv)"; \
        elif [[ -f "/home/linuxbrew/.linuxbrew/bin/brew" ]]; then \
            eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"; \
        fi; \
    fi; \
    cat {{ DOTFILES }}/brew/Brewfile.* | brew bundle --file=-

# ── Link / Unlink ──────────────────────────────────────

# Symlink all stow packages (CLI on all platforms, GUI on macOS only)
link: link-cli link-gui

# Symlink CLI packages (universal — works on macOS, Linux, containers)
link-cli:
    @bash {{ GUARD }} stow "just link-cli" {{ CLI_PACKAGES }}
    @echo "==> Linking CLI dotfiles..."
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" {{ CLI_PACKAGES }}

# Symlink GUI packages (macOS only — no-op on Linux)
link-gui:
    @bash {{ GUARD }} stow "just link-gui" {{ GUI_PACKAGES }}
    @if [[ "$(uname -s)" == "Darwin" ]]; then \
        echo "==> Linking GUI dotfiles..."; \
        cd {{ DOTFILES }} && stow --restow -t "$HOME" {{ GUI_PACKAGES }}; \
    else \
        echo "==> Skipping GUI dotfiles (not macOS)"; \
    fi

# Remove all symlinks
unlink:
    @bash {{ GUARD }} stow "just unlink" {{ ALL_PACKAGES }}
    @echo "==> Unlinking dotfiles..."
    @cd {{ DOTFILES }} && stow --delete -t "$HOME" {{ ALL_PACKAGES }}

# Re-link all packages (alias for link)
relink: link

# ── Per-Package ─────────────────────────────────────────

# Link zsh config
zsh:
    @bash {{ GUARD }} stow "just zsh" zsh
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" zsh

# Link git config
git:
    @bash {{ GUARD }} stow "just git" git
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" git

# Link nvim config
nvim:
    @bash {{ GUARD }} stow "just nvim" nvim
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" nvim

# Link ghostty config
ghostty:
    @bash {{ GUARD }} stow "just ghostty" ghostty
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" ghostty

# Link tmux config
tmux:
    @bash {{ GUARD }} stow "just tmux" tmux
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" tmux

# Link lazygit config
lazygit:
    @bash {{ GUARD }} stow "just lazygit" lazygit
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" lazygit

# Link k9s config
k9s:
    @bash {{ GUARD }} stow "just k9s" k9s
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" k9s

# Link tuicr config
tuicr:
    @bash {{ GUARD }} stow "just tuicr" tuicr
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" tuicr

# Link hunk config
hunk:
    @bash {{ GUARD }} stow "just hunk" hunk
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" hunk

# Register Hunk's hunk-review skill for Claude Code and Codex
hunk-skill:
    bash {{ DOTFILES }}/_install/hunk-skill.sh

# Link worktrunk (wt) config
worktrunk:
    @bash {{ GUARD }} stow "just worktrunk" worktrunk
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" worktrunk

# Install Worktrunk's Claude Code plugin + Codex marketplace
worktrunk-plugins:
    yes | wt config plugins claude install
    yes | wt config plugins codex install

# Register the wt-issue skill (GitLab issue → worktree) for Claude Code and Codex
wt-issue-skill:
    bash {{ DOTFILES }}/_install/wt-issue-skill.sh

# Register self-written git skills (secret audits, Gitmoji commits) for all agents
git-skills:
    bash {{ DOTFILES }}/_install/git-skills.sh

# Mirror Claude marketing plugins (claude-ads, claude-seo) into Codex
codex-marketing-skills:
    bash {{ DOTFILES }}/_install/codex-marketing-skills.sh

# Install/update curated German-law skills (contracts, AGB, GDPR) for all agents
legal-skills:
    bash {{ DOTFILES }}/_install/legal-skills.sh

# Link herdr config
herdr:
    @bash {{ GUARD }} stow "just herdr" herdr
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" herdr

# Link zed config
zed:
    @bash {{ GUARD }} stow "just zed" zed
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" zed

# Retired with the cutover like the rest (its one link is the accidental ~/mcp-servers.json):
# the guard checks the whole home, not the package's paths.
#
# Link claude config
claude:
    @bash {{ GUARD }} stow "just claude"
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" claude

# Sync live ~/.claude/settings.json back into the repo (Claude rewrites it in place, breaking the symlink)
claude-sync:
    @jq 'del(.autoMode.environment)' "$HOME/.claude/settings.json" > {{ DOTFILES }}/claude/.claude/settings.json
    @echo "Synced ~/.claude/settings.json → repo (autoMode.environment stripped)."
    @echo "Review the diff and commit."

# Sync live ~/.clauth/profiles.toml back into the repo
clauth-sync:
    @cp "$HOME/.clauth/profiles.toml" {{ DOTFILES }}/clauth/.clauth/profiles.toml
    @echo "Synced ~/.clauth/profiles.toml → repo. Review the diff and commit."

# Link cursor config
cursor:
    @bash {{ GUARD }} stow "just cursor" cursor
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" cursor

# Link obsidian config
obsidian:
    @bash {{ GUARD }} stow "just obsidian" obsidian
    @cd {{ DOTFILES }} && stow --restow -t "$HOME" obsidian

# ── Updates ─────────────────────────────────────────────

# Update Homebrew packages
update:
    @bash {{ GUARD }} brew "just update"
    brew update
    brew upgrade
    brew cleanup

# ── Brew Lifecycle ──────────────────────────────────────

# Regenerate ~/.Brewfile from split sources
brew-gen:
    @bash {{ GUARD }} brew "just brew-gen"
    cat {{ DOTFILES }}/brew/Brewfile.* > ~/.Brewfile
    @echo "Generated ~/.Brewfile from $(ls -1 {{ DOTFILES }}/brew/Brewfile.* | wc -l | tr -d ' ') sources"

# Homebrew 6.0+ refuses to load formulae from untrusted taps, so taps must be
# added (brew-tap) and trusted (brew-trust) BEFORE bundling. just runs these
# dependencies in order before the recipe body.
#
# Install all packages from split Brewfiles
brew-install: brew-gen brew-tap brew-trust
    brew bundle --file=~/.Brewfile

# Tap all repositories declared in Brewfile.00-taps (prerequisite for trusting)
brew-tap:
    @bash {{ GUARD }} brew "just brew-tap"
    grep -hoE '^tap "[^"]+"' {{ DOTFILES }}/brew/Brewfile.00-taps | sed -E 's/tap "([^"]+)"/\1/' | xargs -L1 brew tap
    @echo "Tapped all repositories from Brewfile.00-taps"

# Trust all non-official taps (Homebrew 6.0+ tap-trust requirement)
brew-trust:
    @bash {{ GUARD }} brew "just brew-trust"
    brew tap | grep -vE '^homebrew/' | xargs brew trust --tap
    @echo "Trusted all non-homebrew taps"

# List all packages from split Brewfiles
brew-list:
    cat {{ DOTFILES }}/brew/Brewfile.* | brew bundle list --file=-

# Read-only: on nix-homebrew Macs nix-darwin's Brewfile, elsewhere ~/.Brewfile (regenerated
# from brew/Brewfile.* first).
#
# Check which packages are not installed
brew-check:
    @rc=0; brewfile="$(bash {{ GUARD }} brewfile)" || rc=$?; \
    case "$rc" in \
        0) brew bundle check --file="$brewfile" ;; \
        1) cat {{ DOTFILES }}/brew/Brewfile.* > ~/.Brewfile && brew bundle check --file=~/.Brewfile ;; \
        *) exit 1 ;; \
    esac

# Remove packages not in Brewfile (dry-run first)
brew-cleanup: brew-gen
    brew bundle cleanup --file=~/.Brewfile

# Force-remove packages not in Brewfile
brew-cleanup-force: brew-gen
    brew bundle cleanup --force --file=~/.Brewfile

# Dump currently installed packages to a temp file for comparison
brew-dump:
    brew bundle dump --describe --file={{ DOTFILES }}/brew/dump.Brewfile --force
    @echo "Dumped to brew/dump.Brewfile — compare with Brewfile.* sources"

# Edit split Brewfiles (opens directory)
brew-edit:
    @echo "Split Brewfiles in {{ DOTFILES }}/brew/"
    @ls -1 {{ DOTFILES }}/brew/Brewfile.*
    @echo ""
    @echo "Edit with: \$EDITOR {{ DOTFILES }}/brew/Brewfile.<category>"

# ── macOS ───────────────────────────────────────────────

# Apply macOS system settings and dock
[macos]
macos:
    @bash {{ GUARD }} macos "just macos"
    @if [[ "${CI:-}" != "true" ]]; then \
        echo "==> Applying macOS settings..."; \
        source {{ DOTFILES }}/_macOS/settings.sh; \
        source {{ DOTFILES }}/_macOS/dock.sh; \
        bash {{ DOTFILES }}/_macOS/touchid-sudo.sh; \
    else \
        echo "==> Skipping macOS settings (CI mode)"; \
    fi

# Configure dock apps
[macos]
dock:
    @bash {{ GUARD }} macos "just dock"
    source {{ DOTFILES }}/_macOS/dock.sh

# Enable Touch ID for sudo (/etc/pam.d/sudo_local)
[macos]
touchid-sudo:
    @bash {{ GUARD }} macos "just touchid-sudo"
    bash {{ DOTFILES }}/_macOS/touchid-sudo.sh

# Create development project folder structure
[macos]
project-folders:
    source {{ DOTFILES }}/_macOS/project-folder-structure.sh

# ── Optional Dev Tools ──────────────────────────────────

# Install Go via g version manager
golang:
    source {{ DOTFILES }}/_install/golang.sh

# Install Rust via rustup
rust:
    source {{ DOTFILES }}/_install/rust.sh

# Install cargo crates from cargo-tools.list (the ones Homebrew has no formula for)
cargo-tools:
    bash {{ DOTFILES }}/_install/cargo-tools.sh

# Update all unpinned crates in cargo-tools.list
cargo-tools-update:
    bash {{ DOTFILES }}/_install/cargo-tools.sh --update

# List cargo-installed crates for drift comparison against cargo-tools.list
cargo-dump:
    @cargo install --list
    @echo ""
    @echo "Compare with {{ DOTFILES }}/_install/cargo-tools.list — anything extra"
    @echo "either belongs in the list, or in brew/Brewfile.* if a formula exists."

# Register the clauth herdr plugin (never writes herdr's config)
clauth:
    bash {{ DOTFILES }}/_install/clauth.sh

# Keep the clauth daemon alive via a launchd agent (loads it; touches the Keychain)
clauth-daemon:
    bash {{ DOTFILES }}/_install/clauth-daemon.sh

# Wire T3 Code to both Claude accounts and Codex (config dirs + settings overlay)
t3:
    bash {{ DOTFILES }}/_install/t3.sh

# Install asdf plugins
asdf:
    source {{ DOTFILES }}/asdf/plugins.sh

# Sync herdr plugins to plugins.list (herdr-lazy) & agent integrations
herdr-plugins:
    bash {{ DOTFILES }}/_install/herdr-plugins.sh

# Update all unpinned herdr plugins (herdr-lazy update)
herdr-plugins-update:
    bash {{ DOTFILES }}/_install/herdr-plugins.sh --update

# Restore herdr plugins to the exact commits in plugins.lock
herdr-plugins-restore:
    bash {{ DOTFILES }}/_install/herdr-plugins.sh --restore

# ── Validation ──────────────────────────────────────────

# Check installed tools and symlinks
check:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "==> Checking stow symlinks..."
    errors=0
    for pkg in {{ ALL_PACKAGES }}; do
        if bash {{ GUARD }} stow "just check" "$pkg" 2>/dev/null; then
            if (cd {{ DOTFILES }} && stow --simulate --restow -t "$HOME" "$pkg") >/dev/null 2>&1; then
                echo "  OK: $pkg"
            else
                echo "  FAIL: $pkg"
                errors=$((errors + 1))
            fi
        else
            echo "  SKIP: $pkg (Home Manager links it)"
        fi
    done
    echo ""
    echo "==> Checking key tools..."
    for tool in brew stow nvim git tmux zsh starship fzf bat eza rg fd lazygit k9s kubectl helm op just; do
        if command -v "$tool" &>/dev/null; then
            echo "  OK: $tool"
        else
            echo "  MISSING: $tool"
            errors=$((errors + 1))
        fi
    done
    if [[ $errors -gt 0 ]]; then
        echo ""
        echo "$errors issue(s) found."
        exit 1
    else
        echo ""
        echo "All checks passed."
    fi

# ── Docker ──────────────────────────────────────────────

# Build all Docker images (local arch)
docker-build: docker-build-nvim docker-build-devenv docker-build-web-terminal docker-build-web-desktop

# Build snic/nvim image
docker-build-nvim:
    docker build -f _images/nvim/Dockerfile -t snic/nvim:latest .

# Build snic/devenv image
docker-build-devenv:
    docker build -f _images/devenv/Dockerfile -t snic/devenv:latest .

# Build snic/devenv-web-terminal image
docker-build-web-terminal:
    docker build -t snic/devenv-web-terminal:latest _images/devenv-web-terminal

# Build snic/devenv-web-desktop image
docker-build-web-desktop:
    docker build -t snic/devenv-web-desktop:latest _images/devenv-web-desktop

# Smoke test all Docker images
docker-test:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "==> Testing snic/nvim..."
    docker run --rm snic/nvim:latest --version | head -1
    docker run --rm snic/nvim:latest --headless -c 'lua print("Plugins: " .. #require("lazy").plugins())' +qa 2>&1
    echo ""
    echo "==> Testing snic/devenv..."
    docker run --rm snic/devenv:latest -c 'starship --version | head -1 && lazygit --version | head -1 && delta --version && tmux -V && nvim --version | head -1'
    echo ""
    echo "==> Testing snic/devenv-web-terminal..."
    docker run --rm --entrypoint ttyd snic/devenv-web-terminal:latest --version
    echo ""
    echo "==> Testing snic/devenv-web-desktop..."
    docker run --rm --entrypoint /opt/selkies/bin/selkies snic/devenv-web-desktop:latest --help 2>&1 | head -1
    docker run --rm --entrypoint supervisord snic/devenv-web-desktop:latest --version
    echo ""
    echo "All Docker tests passed."

# Run interactive devenv with current directory mounted
docker-run:
    docker run -it --rm -v "$(pwd):/home/developer/workspace" snic/devenv:latest

# Start devenv-web-terminal on port 7681 (default: terminal)
docker-run-web-terminal:
    docker run -it --rm -p 7681:7681 -v "$(pwd):/home/developer/workspace" snic/devenv-web-terminal:latest

# Start devenv-web-terminal with tmux
docker-run-web-terminal-tmux:
    docker run -it --rm -p 7681:7681 -v "$(pwd):/home/developer/workspace" -e TTYD_MODE=tmux snic/devenv-web-terminal:latest

# Start devenv-web-terminal with NeoVim
docker-run-web-terminal-nvim:
    docker run -it --rm -p 7681:7681 -v "$(pwd):/home/developer/workspace" -e TTYD_MODE=nvim snic/devenv-web-terminal:latest

# Start devenv-web-desktop on port 3000
docker-run-web-desktop:
    docker run --rm -p 3000:3000 --shm-size=256m snic/devenv-web-desktop:latest

# Multi-arch build + push to Docker Hub
docker-push:
    docker buildx build --platform linux/amd64,linux/arm64 -f _images/nvim/Dockerfile -t snic/nvim:latest --push .
    docker buildx build --platform linux/amd64,linux/arm64 -f _images/devenv/Dockerfile -t snic/devenv:latest --push .
    docker buildx build --platform linux/amd64,linux/arm64 -t snic/devenv-web-terminal:latest --push _images/devenv-web-terminal
    docker buildx build --platform linux/amd64,linux/arm64 -t snic/devenv-web-desktop:latest --push _images/devenv-web-desktop

# Lint Dockerfiles with hadolint
docker-lint:
    hadolint _images/nvim/Dockerfile _images/devenv/Dockerfile _images/devenv-web-terminal/Dockerfile _images/devenv-web-desktop/Dockerfile

# Analyze Docker image layers with dive
docker-dive image="snic/nvim:latest":
    dive {{ image }}

# CI-mode dive analysis (fails on inefficiency thresholds)
docker-dive-ci:
    CI=true dive snic/nvim:latest
    CI=true dive snic/devenv:latest
    CI=true dive snic/devenv-web-terminal:latest
    CI=true dive snic/devenv-web-desktop:latest

# ── Validation ──────────────────────────────────────────

# Lint shell scripts
lint:
    shellcheck _install/*.sh _macOS/*.sh _lib/*.sh _test/*.sh bootstrap.sh install.sh

# Validate stow symlinks (dry-run)
test-symlinks:
    @bash _test/validate-symlinks.sh

# Validate JSON and TOML config syntax
test-configs:
    @bash _test/validate-configs.sh

# Run all validation checks
test: lint test-symlinks test-configs
    @echo "All tests passed."

# ── VM Testing ──────────────────────────────────────────

# Test dotfiles in a macOS VM (Tart, ~5-10 min, Apple Silicon only)
[macos]
test-macos *ARGS:
    @bash _test/vm-test-macos.sh {{ ARGS }}

# Test dotfiles in a macOS VM (interactive — keeps VM open for inspection)
[macos]
test-macos-gui:
    @bash _test/vm-test-macos.sh --interactive

# Test dotfiles in a Linux VM (Lima, ~3-5 min)
test-linux *ARGS:
    @bash _test/vm-test-linux.sh {{ ARGS }}

# Test dotfiles in a Linux VM (interactive)
test-linux-gui:
    @bash _test/vm-test-linux.sh --interactive

# Clean up all test VMs and cached images
vm-clean:
    #!/usr/bin/env bash
    echo "==> Cleaning Tart VMs..."
    for vm in $(tart list 2>/dev/null | awk '/test-dotfiles/{print $2}'); do
        tart stop "$vm" 2>/dev/null || true
        tart delete "$vm" 2>/dev/null || true
    done
    echo "==> Pruning Tart OCI cache..."
    tart prune --older-than 0 2>/dev/null || true
    echo "==> Cleaning Lima VMs..."
    for vm in $(limactl list 2>/dev/null | awk '/test-dotfiles/{print $1}'); do
        limactl stop "$vm" 2>/dev/null || true
        limactl delete -f "$vm" 2>/dev/null || true
    done
    echo "==> Done."

# ── Nix-Darwin ──────────────────────────────────────────
# Nix targets act on the checkout they are run from (worktrees included), not ~/.dotfiles.
# Without a local Nix (this MacBook today) checks run in the Lima eval VM and builds in the Tart lab.

REPO := justfile_directory()
NIX_FLAKE := justfile_directory() / "nix"

# Install Nix with the official installer (first step on a fresh Mac)
nix-install:
    bash {{ REPO }}/_install/nix.sh

# Build a host's system without applying it (default: this Mac's LocalHostName)
nix-build host="":
    h="{{ host }}"; [ -n "$h" ] || h="$(scutil --get LocalHostName)"; darwin-rebuild build --flake "{{ NIX_FLAKE }}#$h"

# Apply a host's system to THIS Mac (default: this Mac's LocalHostName)
nix-switch host="":
    h="{{ host }}"; [ -n "$h" ] || h="$(scutil --get LocalHostName)"; sudo darwin-rebuild switch --flake "{{ NIX_FLAKE }}#$h"

# Roll back to the previous Nix-Darwin generation
nix-rollback:
    sudo darwin-rebuild --rollback

# List Nix-Darwin generations
nix-list:
    darwin-rebuild --list-generations

# Evaluate every host in the registry (Lima eval VM; no local Nix needed)
nix-check:
    bash {{ REPO }}/_test/nix-eval.sh eval

# Format all .nix files with nixfmt (local Nix if present, else the eval VM)
nix-fmt:
    if command -v nix >/dev/null; then cd {{ NIX_FLAKE }} && nix fmt; else bash {{ REPO }}/_test/nix-eval.sh fmt; fi

# Update flake inputs and rewrite nix/flake.lock (local Nix if present, else the Tart lab)
nix-update:
    if command -v nix >/dev/null; then nix flake update --flake {{ NIX_FLAKE }}; else bash {{ REPO }}/_test/nix-lab.sh update; fi

# Create/boot the Tart macOS lab VM with Nix (first run also: just lab-snapshot)
lab-up:
    bash {{ REPO }}/_test/nix-lab.sh up

# Save the current lab VM as the pristine base (fresh Mac + Nix)
lab-snapshot:
    bash {{ REPO }}/_test/nix-lab.sh snapshot

# Recreate the lab VM from the pristine base
lab-reset:
    bash {{ REPO }}/_test/nix-lab.sh reset

# Apply a host to the lab VM over SSH (default: lab-mini)
lab-switch host="lab-mini":
    bash {{ REPO }}/_test/nix-lab.sh switch {{ host }}

# Run bootstrap-nix.sh --local in the lab VM, like on a fresh Mac mini (default: lab-mini)
lab-bootstrap host="lab-mini":
    bash {{ REPO }}/_test/nix-lab.sh bootstrap {{ host }}

# Run the lab assertions (_test/lab-checks) against the lab VM
lab-verify host="lab-mini":
    bash {{ REPO }}/_test/nix-lab.sh verify {{ host }}

# Open a shell in the lab VM
lab-ssh:
    bash {{ REPO }}/_test/nix-lab.sh ssh

# Stop the lab VM
lab-stop:
    bash {{ REPO }}/_test/nix-lab.sh stop

# ── Stow → Home Manager ────────────────────────────────
# Workstation cutover (runbook: _docs/workstation-cutover.md). Acts on ~/.dotfiles — the checkout
# the links point into — from wherever it runs, and switches it (sudo darwin-rebuild of
# ~/.dotfiles/nix). Flags: --dry-run, --verify, --host <name>, --yes, --no-build; hm-to-stow: --restow.

# Hand this Mac's dotfile links from Stow to Home Manager (switches and verifies)
stow-to-hm *flags:
    bash {{ DOTFILES }}/_install/stow-to-hm.sh {{ flags }}

# Hand this Mac's dotfile links back from Home Manager to Stow (switches and verifies)
hm-to-stow *flags:
    bash {{ DOTFILES }}/_install/stow-to-hm.sh --rollback {{ flags }}

# Uninstall the Homebrew font casks the Nix fonts replace (opt-in, after the switch; --dry-run first)
retire-font-casks *flags:
    bash {{ REPO }}/_install/retire-font-casks.sh {{ flags }}

# ── Fleet ───────────────────────────────────────────────
# Host registry, sops secrets and deploys (_install/fleet.sh, runbook: _docs/mac-mini-server.md).
# Positional arguments; name=value works too: just host-add name=mini-01 role=server user=nico

# Register a new host in nix/hosts/hosts.toml (features: space/comma separated)
host-add name role user features="" computer_name="" ssh_host="":
    @bash {{ REPO }}/_install/fleet.sh host-add {{ quote(name) }} {{ quote(role) }} {{ quote(user) }} {{ quote(features) }} {{ quote(computer_name) }} {{ quote(ssh_host) }}

# Scan a bootstrapped host's SSH key → age key in the registry → .sops.yaml → sops updatekeys
host-register host address="":
    @bash {{ REPO }}/_install/fleet.sh host-register {{ quote(host) }} {{ quote(address) }}

# Render .sops.yaml from the registry and nix/keys/admins.age
sops-config:
    @bash {{ REPO }}/_install/fleet.sh sops-config

# Create this machine's admin age key (if missing) and add it to nix/keys/admins.age
secrets-init:
    @bash {{ REPO }}/_install/fleet.sh secrets-init

# Edit a host's secret group with sops (nix/secrets/<host>/<group>.yaml)
secrets-edit host group:
    @bash {{ REPO }}/_install/fleet.sh secrets-edit {{ quote(host) }} {{ quote(group) }}

# Generate Nod's .env into nix/secrets/<host>/nod.yaml (never overwrites without --force)
nod-secrets host *flags:
    @bash {{ REPO }}/_install/fleet.sh nod-secrets {{ quote(host) }} {{ flags }}

# Store a Tailscale auth key (read from stdin) in nix/secrets/<host>/tailscale.yaml
tailscale-authkey host:
    @bash {{ REPO }}/_install/fleet.sh tailscale-authkey {{ quote(host) }}

# Create ~/.ssh/id_ed25519_fleet (if missing) and publish its .pub in nix/keys/ssh/
fleet-key:
    @bash {{ REPO }}/_install/fleet.sh fleet-key

# Deploy a host over SSH via fleet-apply (pushed + signed commits only)
deploy host address="":
    @bash {{ REPO }}/_install/fleet.sh deploy {{ quote(host) }} {{ if address == "" { "" } else { quote(address) } }}

# Offline tests for the fleet tooling (temporary registry copy, fake sops/ssh)
fleet-test:
    @bash {{ REPO }}/_test/fleet-test.sh

# Offline tests for the Stow ↔ Home Manager cutover and its guards (throwaway homes, fake switch)
cutover-test:
    @bash {{ REPO }}/_test/cutover-test.sh

# All offline fleet tests: fleet tooling, cutover, server agent scripts, Dock list sync (Nix via the eval VM)
nix-test: fleet-test cutover-test
    @bash {{ REPO }}/_test/server-agents-test.sh
    @bash {{ REPO }}/_test/dock-sync-test.sh

# ── Help ───────────────────────────────────────────────

# Show available recipes
help:
    @just --list
