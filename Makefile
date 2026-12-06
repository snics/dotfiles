# Dotfiles — https://github.com/snics/dotfiles
# Usage: make <target>
# List all targets: make help
#
# This Makefile mirrors the justfile. Both must stay in sync.
# The justfile is the primary interface; this is the universal fallback.

SHELL := /bin/bash
DOTFILES := $(HOME)/.dotfiles
# This Makefile (for the sub-make of `all`), read before anything is included.
SELF := $(abspath $(lastword $(MAKEFILE_LIST)))
# Stops Homebrew + Stow steps where nix-darwin / Home Manager own the job (_lib/nix-guard.sh).
GUARD := $(patsubst %/,%,$(dir $(SELF)))/_lib/nix-guard.sh

# Stow package lists (CLI = universal, GUI = macOS only)
CLI_PACKAGES := zsh git nvim tmux lazygit k9s tuicr hunk worktrunk herdr claude
GUI_PACKAGES := ghostty zed cursor obsidian
ALL_PACKAGES := $(CLI_PACKAGES) $(GUI_PACKAGES)

.PHONY: all install link link-cli link-gui unlink relink update macos dock touchid-sudo project-folders \
        golang rust cargo-tools cargo-tools-update cargo-dump clauth clauth-sync clauth-daemon t3 asdf \
        herdr-plugins herdr-plugins-update herdr-plugins-restore check lint test test-symlinks test-configs help \
        zsh git nvim ghostty tmux lazygit k9s tuicr hunk hunk-skill worktrunk worktrunk-plugins wt-issue-skill git-skills codex-marketing-skills legal-skills herdr zed claude cursor obsidian \
        brew-gen brew-install brew-tap brew-trust brew-list brew-check brew-cleanup \
        brew-cleanup-force brew-dump brew-edit \
        docker-build docker-build-nvim docker-build-devenv docker-build-web-terminal docker-build-web-desktop \
        docker-test docker-run docker-run-web-terminal docker-run-web-terminal-tmux docker-run-web-terminal-nvim \
        docker-run-web-desktop docker-push docker-lint \
        docker-dive docker-dive-ci \
        test-macos test-macos-gui test-linux test-linux-gui vm-clean \
        nix-install nix-build nix-switch nix-rollback nix-list nix-check nix-fmt nix-update \
        lab-up lab-snapshot lab-reset lab-switch lab-bootstrap lab-verify lab-ssh lab-stop \
        stow-to-hm hm-to-stow retire-font-casks \
        host-add host-register sops-config secrets-init secrets-edit nod-secrets tailscale-authkey \
        fleet-key deploy fleet-test cutover-test nix-test

# ── Full Setup ──────────────────────────────────────────

# install, link and the macOS step run one after another in all's recipe, each only once the one
# before it succeeded — like `just all`, which stops at the first failure. No prerequisites:
# `make -k` would go on to the next one (link's Stow runs after a refused install), and -S
# cancels a -k the sub-makes inherit, so link also stops at a refused link-cli.
all: ## Full setup: brew + link + macos (macOS settings skipped on Linux)
	@$(MAKE) --no-print-directory -S -f $(SELF) install && \
		$(MAKE) --no-print-directory -S -f $(SELF) link && \
		$(MAKE) --no-print-directory -S -f $(SELF) macos
	@echo "Done! Open a new shell to apply changes."

# ── Install ─────────────────────────────────────────────

install: ## Install Homebrew and all packages from Brewfile
	@bash $(GUARD) brew "make install"
	@echo "==> Installing Homebrew packages..."
	@if ! command -v brew &>/dev/null; then \
		/bin/bash -c "$$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; \
		if [ -f "/opt/homebrew/bin/brew" ]; then \
			eval "$$(/opt/homebrew/bin/brew shellenv)"; \
		elif [ -f "/home/linuxbrew/.linuxbrew/bin/brew" ]; then \
			eval "$$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"; \
		fi; \
	fi; \
	cat $(DOTFILES)/brew/Brewfile.* | brew bundle --file=-

# ── Link / Unlink ──────────────────────────────────────

# Sequential like `just link`: with prerequisites, `make -k -j` would stow the GUI packages while
# the CLI step fails.
link: ## Symlink all stow packages (CLI on all platforms, GUI on macOS only)
	@$(MAKE) --no-print-directory -S -f $(SELF) link-cli && \
		$(MAKE) --no-print-directory -S -f $(SELF) link-gui

link-cli: ## Symlink CLI packages (universal)
	@bash $(GUARD) stow "make link-cli" $(CLI_PACKAGES)
	@echo "==> Linking CLI dotfiles..."
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" $(CLI_PACKAGES)

link-gui: ## Symlink GUI packages (macOS only)
	@bash $(GUARD) stow "make link-gui" $(GUI_PACKAGES)
	@if [[ "$$(uname -s)" == "Darwin" ]]; then \
		echo "==> Linking GUI dotfiles..."; \
		cd $(DOTFILES) && stow --restow -t "$(HOME)" $(GUI_PACKAGES); \
	else \
		echo "==> Skipping GUI dotfiles (not macOS)"; \
	fi

unlink: ## Remove all symlinks
	@bash $(GUARD) stow "make unlink" $(ALL_PACKAGES)
	@echo "==> Unlinking dotfiles..."
	@cd $(DOTFILES) && stow --delete -t "$(HOME)" $(ALL_PACKAGES)

relink: link ## Re-link all packages

# ── Per-Package ─────────────────────────────────────────

zsh: ## Link zsh config
	@bash $(GUARD) stow "make zsh" zsh
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" zsh

git: ## Link git config
	@bash $(GUARD) stow "make git" git
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" git

nvim: ## Link nvim config
	@bash $(GUARD) stow "make nvim" nvim
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" nvim

ghostty: ## Link ghostty config
	@bash $(GUARD) stow "make ghostty" ghostty
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" ghostty

tmux: ## Link tmux config
	@bash $(GUARD) stow "make tmux" tmux
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" tmux

lazygit: ## Link lazygit config
	@bash $(GUARD) stow "make lazygit" lazygit
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" lazygit

k9s: ## Link k9s config
	@bash $(GUARD) stow "make k9s" k9s
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" k9s

tuicr: ## Link tuicr config
	@bash $(GUARD) stow "make tuicr" tuicr
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" tuicr

hunk: ## Link hunk config
	@bash $(GUARD) stow "make hunk" hunk
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" hunk

hunk-skill: ## Register Hunk's hunk-review skill for Claude Code and Codex
	bash $(DOTFILES)/_install/hunk-skill.sh

worktrunk: ## Link worktrunk (wt) config
	@bash $(GUARD) stow "make worktrunk" worktrunk
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" worktrunk

worktrunk-plugins: ## Install Worktrunk's Claude Code plugin + Codex marketplace
	yes | wt config plugins claude install
	yes | wt config plugins codex install

wt-issue-skill: ## Register the wt-issue skill (GitLab issue → worktree) for Claude Code and Codex
	bash $(DOTFILES)/_install/wt-issue-skill.sh

git-skills: ## Register self-written git skills (secret audits, Gitmoji commits) for all agents
	bash $(DOTFILES)/_install/git-skills.sh

codex-marketing-skills: ## Mirror Claude marketing plugins (claude-ads, claude-seo) into Codex
	bash $(DOTFILES)/_install/codex-marketing-skills.sh

legal-skills: ## Install/update curated German-law skills (contracts, AGB, GDPR) for all agents
	bash $(DOTFILES)/_install/legal-skills.sh

herdr: ## Link herdr config
	@bash $(GUARD) stow "make herdr" herdr
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" herdr

zed: ## Link zed config
	@bash $(GUARD) stow "make zed" zed
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" zed

# claude is retired with the cutover like the rest (its one link is the accidental
# ~/mcp-servers.json): the guard checks the whole home, not the package's paths.
claude: ## Link claude config
	@bash $(GUARD) stow "make claude"
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" claude

claude-sync: ## Sync live ~/.claude/settings.json back into the repo (strips autoMode.environment)
	@jq 'del(.autoMode.environment)' "$(HOME)/.claude/settings.json" > $(DOTFILES)/claude/.claude/settings.json
	@echo "Synced ~/.claude/settings.json -> repo (autoMode.environment stripped)."
	@echo "Review the diff and commit."

clauth-sync: ## Sync live ~/.clauth/profiles.toml back into the repo
	@cp "$(HOME)/.clauth/profiles.toml" $(DOTFILES)/clauth/.clauth/profiles.toml
	@echo "Synced ~/.clauth/profiles.toml -> repo. Review the diff and commit."

cursor: ## Link cursor config
	@bash $(GUARD) stow "make cursor" cursor
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" cursor

obsidian: ## Link obsidian config
	@bash $(GUARD) stow "make obsidian" obsidian
	@cd $(DOTFILES) && stow --restow -t "$(HOME)" obsidian

# ── Updates ─────────────────────────────────────────────

update: ## Update Homebrew packages
	@bash $(GUARD) brew "make update"
	brew update
	brew upgrade
	brew cleanup

# ── Brew Lifecycle ──────────────────────────────────────

brew-gen: ## Regenerate ~/.Brewfile from split sources
	@bash $(GUARD) brew "make brew-gen"
	cat $(DOTFILES)/brew/Brewfile.* > ~/.Brewfile
	@echo "Generated ~/.Brewfile from $$(ls -1 $(DOTFILES)/brew/Brewfile.* | wc -l | tr -d ' ') sources"

brew-install: brew-gen ## Install all packages from split Brewfiles
	$(MAKE) brew-tap
	$(MAKE) brew-trust
	brew bundle --file=~/.Brewfile

brew-tap: ## Tap all repositories declared in Brewfile.00-taps (prerequisite for trusting)
	@bash $(GUARD) brew "make brew-tap"
	grep -hoE '^tap "[^"]+"' $(DOTFILES)/brew/Brewfile.00-taps | sed -E 's/tap "([^"]+)"/\1/' | xargs -L1 brew tap
	@echo "Tapped all repositories from Brewfile.00-taps"

brew-trust: ## Trust all non-official taps (Homebrew 6.0+ tap-trust requirement)
	@bash $(GUARD) brew "make brew-trust"
	brew tap | grep -vE '^homebrew/' | xargs brew trust --tap
	@echo "Trusted all non-homebrew taps"

brew-list: ## List all packages from split Brewfiles
	cat $(DOTFILES)/brew/Brewfile.* | brew bundle list --file=-

# Read-only: on nix-homebrew Macs nix-darwin's Brewfile, elsewhere ~/.Brewfile (regenerated first).
brew-check: ## Check which packages are not installed
	@rc=0; brewfile="$$(bash $(GUARD) brewfile)" || rc=$$?; \
	case "$$rc" in \
		0) brew bundle check --file="$$brewfile" ;; \
		1) cat $(DOTFILES)/brew/Brewfile.* > ~/.Brewfile && brew bundle check --file=~/.Brewfile ;; \
		*) exit 1 ;; \
	esac

brew-cleanup: brew-gen ## Remove packages not in Brewfile (dry-run)
	brew bundle cleanup --file=~/.Brewfile

brew-cleanup-force: brew-gen ## Force-remove packages not in Brewfile
	brew bundle cleanup --force --file=~/.Brewfile

brew-dump: ## Dump installed packages for comparison
	brew bundle dump --describe --file=$(DOTFILES)/brew/dump.Brewfile --force
	@echo "Dumped to brew/dump.Brewfile — compare with Brewfile.* sources"

brew-edit: ## Edit split Brewfiles (shows directory)
	@echo "Split Brewfiles in $(DOTFILES)/brew/"
	@ls -1 $(DOTFILES)/brew/Brewfile.*
	@echo ""
	@echo "Edit with: $$EDITOR $(DOTFILES)/brew/Brewfile.<category>"

# ── macOS ───────────────────────────────────────────────

macos: ## Apply macOS system settings and dock
	@bash $(GUARD) macos "make macos"
	@if [[ "$$(uname -s)" != "Darwin" ]]; then \
		echo "==> Skipping macOS settings (not macOS)"; \
	elif [[ "$${CI:-}" != "true" ]]; then \
		echo "==> Applying macOS settings..."; \
		source $(DOTFILES)/_macOS/settings.sh; \
		source $(DOTFILES)/_macOS/dock.sh; \
		bash $(DOTFILES)/_macOS/touchid-sudo.sh; \
	else \
		echo "==> Skipping macOS settings (CI mode)"; \
	fi

dock: ## Configure dock apps
	@bash $(GUARD) macos "make dock"
	source $(DOTFILES)/_macOS/dock.sh

touchid-sudo: ## Enable Touch ID for sudo (/etc/pam.d/sudo_local)
	@bash $(GUARD) macos "make touchid-sudo"
	bash $(DOTFILES)/_macOS/touchid-sudo.sh

project-folders: ## Create development project folder structure
	source $(DOTFILES)/_macOS/project-folder-structure.sh

# ── Optional Dev Tools ──────────────────────────────────

golang: ## Install Go via g version manager
	source $(DOTFILES)/_install/golang.sh

rust: ## Install Rust via rustup
	source $(DOTFILES)/_install/rust.sh

cargo-tools: ## Install cargo crates from cargo-tools.list (no Homebrew formula)
	bash $(DOTFILES)/_install/cargo-tools.sh

cargo-tools-update: ## Update all unpinned crates in cargo-tools.list
	bash $(DOTFILES)/_install/cargo-tools.sh --update

cargo-dump: ## List cargo-installed crates for drift comparison
	@cargo install --list
	@echo ""
	@echo "Compare with $(DOTFILES)/_install/cargo-tools.list — anything extra"
	@echo "either belongs in the list, or in brew/Brewfile.* if a formula exists."

clauth: ## Register the clauth herdr plugin (never writes herdr's config)
	bash $(DOTFILES)/_install/clauth.sh

clauth-daemon: ## Keep the clauth daemon alive via a launchd agent (loads it; touches the Keychain)
	bash $(DOTFILES)/_install/clauth-daemon.sh

t3: ## Wire T3 Code to both Claude accounts and Codex (config dirs + settings overlay)
	bash $(DOTFILES)/_install/t3.sh

asdf: ## Install asdf plugins
	source $(DOTFILES)/asdf/plugins.sh

herdr-plugins: ## Sync herdr plugins to plugins.list (herdr-lazy) & agent integrations
	bash $(DOTFILES)/_install/herdr-plugins.sh

herdr-plugins-update: ## Update all unpinned herdr plugins (herdr-lazy update)
	bash $(DOTFILES)/_install/herdr-plugins.sh --update

herdr-plugins-restore: ## Restore herdr plugins to the exact commits in plugins.lock
	bash $(DOTFILES)/_install/herdr-plugins.sh --restore

# ── Validation ──────────────────────────────────────────

check: ## Check installed tools and symlinks
	@echo "==> Checking stow symlinks..."
	@errors=0; \
	for pkg in $(ALL_PACKAGES); do \
		if bash $(GUARD) stow "make check" "$$pkg" 2>/dev/null; then \
			if (cd $(DOTFILES) && stow --simulate --restow -t "$(HOME)" "$$pkg") >/dev/null 2>&1; then \
				echo "  OK: $$pkg"; \
			else \
				echo "  FAIL: $$pkg"; \
				errors=$$((errors + 1)); \
			fi; \
		else \
			echo "  SKIP: $$pkg (Home Manager links it)"; \
		fi; \
	done; \
	echo ""; \
	echo "==> Checking key tools..."; \
	for tool in brew stow nvim git tmux zsh starship fzf bat eza rg fd lazygit k9s kubectl helm op just; do \
		if command -v "$$tool" &>/dev/null; then \
			echo "  OK: $$tool"; \
		else \
			echo "  MISSING: $$tool"; \
			errors=$$((errors + 1)); \
		fi; \
	done; \
	if [[ $$errors -gt 0 ]]; then \
		echo ""; \
		echo "$$errors issue(s) found."; \
		exit 1; \
	else \
		echo ""; \
		echo "All checks passed."; \
	fi

# ── Docker ──────────────────────────────────────────────

docker-build: docker-build-nvim docker-build-devenv docker-build-web-terminal docker-build-web-desktop ## Build all Docker images

docker-build-nvim: ## Build snic/nvim image
	docker build -f _images/nvim/Dockerfile -t snic/nvim:latest .

docker-build-devenv: ## Build snic/devenv image
	docker build -f _images/devenv/Dockerfile -t snic/devenv:latest .

docker-build-web-terminal: ## Build snic/devenv-web-terminal image
	docker build -t snic/devenv-web-terminal:latest _images/devenv-web-terminal

docker-build-web-desktop: ## Build snic/devenv-web-desktop image
	docker build -t snic/devenv-web-desktop:latest _images/devenv-web-desktop

docker-test: ## Smoke test all Docker images
	@echo "==> Testing snic/nvim..."
	@docker run --rm snic/nvim:latest --version | head -1
	@docker run --rm snic/nvim:latest --headless -c 'lua print("Plugins: " .. #require("lazy").plugins())' +qa 2>&1
	@echo ""
	@echo "==> Testing snic/devenv..."
	@docker run --rm snic/devenv:latest -c 'starship --version | head -1 && lazygit --version | head -1 && delta --version && tmux -V && nvim --version | head -1'
	@echo ""
	@echo "==> Testing snic/devenv-web-terminal..."
	@docker run --rm --entrypoint ttyd snic/devenv-web-terminal:latest --version
	@echo ""
	@echo "==> Testing snic/devenv-web-desktop..."
	@docker run --rm --entrypoint /opt/selkies/bin/selkies snic/devenv-web-desktop:latest --help 2>&1 | head -1
	@docker run --rm --entrypoint supervisord snic/devenv-web-desktop:latest --version
	@echo ""
	@echo "All Docker tests passed."

docker-run: ## Run interactive devenv with current directory mounted
	docker run -it --rm -v "$$(pwd):/home/developer/workspace" snic/devenv:latest

docker-run-web-terminal: ## Start devenv-web-terminal on port 7681 (default: terminal)
	docker run -it --rm -p 7681:7681 -v "$$(pwd):/home/developer/workspace" snic/devenv-web-terminal:latest

docker-run-web-terminal-tmux: ## Start devenv-web-terminal with tmux
	docker run -it --rm -p 7681:7681 -v "$$(pwd):/home/developer/workspace" -e TTYD_MODE=tmux snic/devenv-web-terminal:latest

docker-run-web-terminal-nvim: ## Start devenv-web-terminal with NeoVim
	docker run -it --rm -p 7681:7681 -v "$$(pwd):/home/developer/workspace" -e TTYD_MODE=nvim snic/devenv-web-terminal:latest

docker-run-web-desktop: ## Start devenv-web-desktop on port 3000
	docker run --rm -p 3000:3000 --shm-size=256m snic/devenv-web-desktop:latest

docker-push: ## Multi-arch build + push to Docker Hub
	docker buildx build --platform linux/amd64,linux/arm64 -f _images/nvim/Dockerfile -t snic/nvim:latest --push .
	docker buildx build --platform linux/amd64,linux/arm64 -f _images/devenv/Dockerfile -t snic/devenv:latest --push .
	docker buildx build --platform linux/amd64,linux/arm64 -t snic/devenv-web-terminal:latest --push _images/devenv-web-terminal
	docker buildx build --platform linux/amd64,linux/arm64 -t snic/devenv-web-desktop:latest --push _images/devenv-web-desktop

docker-lint: ## Lint Dockerfiles with hadolint
	hadolint _images/nvim/Dockerfile _images/devenv/Dockerfile _images/devenv-web-terminal/Dockerfile _images/devenv-web-desktop/Dockerfile

docker-dive: ## Analyze Docker image layers with dive
	dive $(or $(IMAGE),snic/nvim:latest)

docker-dive-ci: ## CI-mode dive analysis (fails on inefficiency)
	CI=true dive snic/nvim:latest
	CI=true dive snic/devenv:latest
	CI=true dive snic/devenv-web-terminal:latest
	CI=true dive snic/devenv-web-desktop:latest

# ── Validation ──────────────────────────────────────────

lint: ## Lint shell scripts
	shellcheck _install/*.sh _macOS/*.sh _lib/*.sh _test/*.sh bootstrap.sh install.sh

test-symlinks: ## Validate stow symlinks (dry-run)
	@bash _test/validate-symlinks.sh

test-configs: ## Validate JSON and TOML config syntax
	@bash _test/validate-configs.sh

test: lint test-symlinks test-configs ## Run all validation checks
	@echo "All tests passed."

# ── VM Testing ──────────────────────────────────────────

test-macos: ## Test dotfiles in a macOS VM (Tart, Apple Silicon only)
	@if [[ "$$(uname -s)" != "Darwin" ]]; then \
		echo "==> Skipping macOS VM test (not macOS)"; \
	else \
		bash _test/vm-test-macos.sh $(ARGS); \
	fi

test-macos-gui: ## Test dotfiles in a macOS VM (interactive, keeps VM open)
	@if [[ "$$(uname -s)" != "Darwin" ]]; then \
		echo "==> Skipping macOS VM test (not macOS)"; \
	else \
		bash _test/vm-test-macos.sh --interactive; \
	fi

test-linux: ## Test dotfiles in a Linux VM (Lima)
	bash _test/vm-test-linux.sh $(ARGS)

test-linux-gui: ## Test dotfiles in a Linux VM (interactive)
	bash _test/vm-test-linux.sh --interactive

vm-clean: ## Clean up all test VMs and cached images
	@echo "==> Cleaning Tart VMs..."
	@for vm in $$(tart list 2>/dev/null | awk '/test-dotfiles/{print $$2}'); do \
		tart stop "$$vm" 2>/dev/null || true; \
		tart delete "$$vm" 2>/dev/null || true; \
	done
	@echo "==> Pruning Tart OCI cache..."
	@tart prune --older-than 0 2>/dev/null || true
	@echo "==> Cleaning Lima VMs..."
	@for vm in $$(limactl list 2>/dev/null | awk '/test-dotfiles/{print $$1}'); do \
		limactl stop "$$vm" 2>/dev/null || true; \
		limactl delete -f "$$vm" 2>/dev/null || true; \
	done
	@echo "==> Done."

# ── Nix-Darwin ──────────────────────────────────────────
# Nix targets act on the checkout they are run from (worktrees included), not ~/.dotfiles.
# Without a local Nix (this MacBook today) checks run in the Lima eval VM and builds in the Tart lab.

REPO := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
NIX_FLAKE := $(REPO)/nix
host ?=

nix-install: ## Install Nix with the official installer (first step on a fresh Mac)
	bash $(REPO)/_install/nix.sh

nix-build: ## Build a host's system without applying it (host=<name>, default: LocalHostName)
	h="$(host)"; [ -n "$$h" ] || h="$$(scutil --get LocalHostName)"; darwin-rebuild build --flake "$(NIX_FLAKE)#$$h"

nix-switch: ## Apply a host's system to THIS Mac (host=<name>, default: LocalHostName)
	h="$(host)"; [ -n "$$h" ] || h="$$(scutil --get LocalHostName)"; sudo darwin-rebuild switch --flake "$(NIX_FLAKE)#$$h"

nix-rollback: ## Roll back to the previous Nix-Darwin generation
	sudo darwin-rebuild --rollback

nix-list: ## List Nix-Darwin generations
	darwin-rebuild --list-generations

nix-check: ## Evaluate every host in the registry (Lima eval VM; no local Nix needed)
	bash $(REPO)/_test/nix-eval.sh eval

nix-fmt: ## Format all .nix files with nixfmt (local Nix if present, else the eval VM)
	if command -v nix >/dev/null; then cd $(NIX_FLAKE) && nix fmt; else bash $(REPO)/_test/nix-eval.sh fmt; fi

nix-update: ## Update flake inputs and rewrite nix/flake.lock (local Nix, else the Tart lab)
	if command -v nix >/dev/null; then nix flake update --flake $(NIX_FLAKE); else bash $(REPO)/_test/nix-lab.sh update; fi

lab-up: ## Create/boot the Tart macOS lab VM with Nix (first run also: make lab-snapshot)
	bash $(REPO)/_test/nix-lab.sh up

lab-snapshot: ## Save the current lab VM as the pristine base (fresh Mac + Nix)
	bash $(REPO)/_test/nix-lab.sh snapshot

lab-reset: ## Recreate the lab VM from the pristine base
	bash $(REPO)/_test/nix-lab.sh reset

lab-switch: ## Apply a host to the lab VM over SSH (host=<name>, default: lab-mini)
	bash $(REPO)/_test/nix-lab.sh switch $(or $(host),lab-mini)

lab-bootstrap: ## Run bootstrap-nix.sh --local in the lab VM, like on a fresh Mac mini (host=<name>, default: lab-mini)
	bash $(REPO)/_test/nix-lab.sh bootstrap $(or $(host),lab-mini)

lab-verify: ## Run the lab assertions (_test/lab-checks) against the lab VM
	bash $(REPO)/_test/nix-lab.sh verify $(or $(host),lab-mini)

lab-ssh: ## Open a shell in the lab VM
	bash $(REPO)/_test/nix-lab.sh ssh

lab-stop: ## Stop the lab VM
	bash $(REPO)/_test/nix-lab.sh stop

# ── Stow → Home Manager ────────────────────────────────
# Workstation cutover (runbook: _docs/workstation-cutover.md). Acts on ~/.dotfiles — the checkout
# the links point into — from wherever it runs, and switches it (sudo darwin-rebuild of
# ~/.dotfiles/nix). make stow-to-hm [host=<name>] [ARGS="--dry-run"]

stow-to-hm: ## Hand this Mac's dotfile links from Stow to Home Manager, switch, verify (host= ARGS="--dry-run|--verify|--yes")
	bash $(DOTFILES)/_install/stow-to-hm.sh $(if $(host),--host $(host),) $(ARGS)

hm-to-stow: ## Hand this Mac's dotfile links back from Home Manager to Stow (host= ARGS="--dry-run|--yes|--restow")
	bash $(DOTFILES)/_install/stow-to-hm.sh --rollback $(if $(host),--host $(host),) $(ARGS)

retire-font-casks: ## Uninstall the Homebrew font casks the Nix fonts replace (opt-in; ARGS="--dry-run|--yes")
	bash $(REPO)/_install/retire-font-casks.sh $(ARGS)

# ── Fleet ───────────────────────────────────────────────
# Host registry, sops secrets and deploys (_install/fleet.sh, runbook: _docs/mac-mini-server.md).
# make host-add name=mini-01 role=server user=nico features="t3-server nod" [computer_name=… ssh_host=…]
# Arguments are read as "$$var": make exports command-line variables, so quotes in values survive.

host-add: ## Register a new host in nix/hosts/hosts.toml (name= role= user= [features= computer_name= ssh_host=])
	@bash $(REPO)/_install/fleet.sh host-add "$$name" "$$role" "$$user" "$$features" "$$computer_name" "$$ssh_host"

host-register: ## Scan a bootstrapped host's SSH key → age key → .sops.yaml → sops updatekeys (host= [address=])
	@bash $(REPO)/_install/fleet.sh host-register "$$host" "$$address"

sops-config: ## Render .sops.yaml from the registry and nix/keys/admins.age
	@bash $(REPO)/_install/fleet.sh sops-config

secrets-init: ## Create this machine's admin age key (if missing) and add it to nix/keys/admins.age
	@bash $(REPO)/_install/fleet.sh secrets-init

secrets-edit: ## Edit a host's secret group with sops (host= group=)
	@bash $(REPO)/_install/fleet.sh secrets-edit "$$host" "$$group"

nod-secrets: ## Generate Nod's .env into nix/secrets/<host>/nod.yaml (host= [force=1]; never overwrites otherwise)
	@bash $(REPO)/_install/fleet.sh nod-secrets "$$host" $(if $(filter 1 true yes,$(force)),--force,)

tailscale-authkey: ## Store a Tailscale auth key (read from stdin) in nix/secrets/<host>/tailscale.yaml (host=)
	@bash $(REPO)/_install/fleet.sh tailscale-authkey "$$host"

fleet-key: ## Create ~/.ssh/id_ed25519_fleet (if missing) and publish its .pub in nix/keys/ssh/
	@bash $(REPO)/_install/fleet.sh fleet-key

deploy: ## Deploy a host over SSH via fleet-apply (host= [address=]; pushed + signed commits only)
	@bash $(REPO)/_install/fleet.sh deploy "$$host" $${address:+"$$address"}

fleet-test: ## Offline tests for the fleet tooling (temporary registry copy, fake sops/ssh)
	@bash $(REPO)/_test/fleet-test.sh

cutover-test: ## Offline tests for the Stow ↔ Home Manager cutover and its guards (throwaway homes, fake switch)
	@bash $(REPO)/_test/cutover-test.sh

nix-test: fleet-test cutover-test ## All offline fleet tests: fleet tooling, cutover, server agent scripts, Dock list sync
	@bash $(REPO)/_test/server-agents-test.sh
	@bash $(REPO)/_test/dock-sync-test.sh

# ── Help ────────────────────────────────────────────────

help: ## Show this help
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'
