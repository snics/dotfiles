# Dotfiles TODO — Pre-Nix Cleanup

> Alles was erledigt sein muss bevor Phase 3 (Nix-Darwin + Home Manager) beginnt.
> Erstellt: 2026-04-13 | Basiert auf: Codex Audit, CloudMem Review, Code-Scan

## Priority: HIGH — Bugs & Broken Things

### Docker Images Rebuild (nach NeoVim 0.12 Migration)
- [x] `_images/nvim/Dockerfile` — nvim-treesitter wechselte von `master` → `main` Branch, braucht jetzt `tree-sitter-cli` zum Kompilieren
- [x] `_images/devenv/Dockerfile` — gleicher Treesitter-Impact + neue Plugins (kustomize.nvim, kubeconform source)
- [x] `_images/devenv-web-terminal/Dockerfile` — basiert auf devenv, Rebuild nötig
- [x] Docker Builds sind nicht fail-closed: Homebrew-Fehler werden gesammelt aber nicht abgebrochen (nvim Dockerfile Zeile 114: `TSUpdate || true`, Mason best-effort)
- [x] Smoke Tests nach Rebuild verifizieren

### Justfile/Makefile Sync
- [x] `help` Target fehlt im Justfile (Makefile hat es, verletzt CLAUDE.md Sync-Regel)

### Lint Coverage
- [x] `just lint` / `make lint` prüfen `_test/*.sh` nicht — ShellCheck Findings werden nie exercised

### macOS VM Test
- [x] `_test/vm-test-macos.sh` Zeile 143-144: fehlgeschlagene Homebrew-Installs werden maskiert

## Priority: MEDIUM — Code Quality & Warnings

### ShellCheck Findings
- [x] `_install/claude.sh:10` — `BASH_SOURCE` sollte `[0]` verwenden
- [x] `_macOS/dock-apps.sh:48,68` — Arrays sehen aus ShellCheck-Sicht unused aus
- [x] `_macOS/project-folder-structure.sh:31` — `read` ohne `-r` Flag
- [x] `_test/vm-test-macos.sh:98` — `SSH_OPTS` sollte ein Array sein

### bootstrap.sh
- [x] `git pull --ff-only` Fehler werden unterdrückt (Zeile 46) — bei divergiertem Repo bleibt stale Checkout

### Deprecated Brew Packages
- [x] `qmk-toolbox` Cask ist upstream deprecated — evaluieren ob noch nötig oder entfernen

## Priority: LOW — Incomplete Features & TODOs

### Phase 0.4: Obsidian (90% fertig)
- [ ] `_install/obsidian.sh` erstellen (kopiert Config nach iCloud Vault)
- [ ] `backup-obsidian` Zsh-Funktion (rsync Config zurück ins Repo)
- [ ] In install.sh / justfile verdrahten
- [ ] iCloud Sync testen

### NeoVim TODOs
- [x] `tofu-ls` — eingebaut mit manueller Server-Config (nvim-lspconfig hat noch kein Default)
- [ ] `pkl-ls` — wartet auf nvim-lspconfig Mapping (Mason hat das Paket, aber kein lspconfig Support)
- [x] `codecompanion.lua:1` — OpenRouter Adapter — plugin updated, test pending
- [x] `codecompanion.lua:2` — claude-code-acp Auth — claudecode.nvim added (reuses CLI OAuth), ACP needs setup-token
- [x] `codecompanion.lua:3` — codex-acp Auth — needs `codex` interactive login (documented)

### Docker TODOs
- [ ] `_images/devenv-web-terminal` — ghostty-web Migration wenn Ghostty v1.0 mit libghostty-vt WASM kommt

### Zsh TODOs
- [ ] `zsh/functions/update.zsh:5` — ZeroBrew evaluieren (https://github.com/lucasgelfond/zerobrew)

## Priority: FUTURE — Phase 3 (Nix-Darwin + Home Manager)

> Erst starten wenn alle obigen Items erledigt oder bewusst deferred sind.
> Plan refined 2026-05-27: 3 sequentielle Specs statt tier-based.

### Spec 1 — Foundation → superseded by the fleet design [IMPLEMENTED 2026-11-27, branch `feat/nix-server-migration`]
Spec: `docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md` ·
Plan: `docs/superpowers/plans/2026-11-27-nix-fleet-mac-mini-server.md` ·
Decisions: `_planning/nix-research/findings-2026-11-27.md` · Runbook: `_docs/mac-mini-server.md`
- [x] Official NixOS installer (replaces Determinate); nix-darwin manages Nix
- [x] Host registry `nix/hosts/hosts.toml`, roles (base/server/workstation), features, per-host overrides
- [x] Channels: servers on 26.05 (stable), workstations on unstable; AI/config-coupled tools from unstable
- [x] Server role: power, updates, SSH (fleet keys), login window, deploy sudo rule, Tailscale, packages, HM dotfile links, zsh without Homebrew
- [x] Features: `t3-server` (T3 nightly service + Tailscale Serve 443), `nod` (Colima + Nod self-host, watchdog, backups), `ai-browser`
- [x] Fleet tooling: `host-add`, `host-register`, `secrets-*`, `nod-secrets`, `tailscale-authkey`, `fleet-key`, `deploy`, `bootstrap-nix.sh`
- [x] Lab: `_test/nix-lab.sh` (Tart, real switch over SSH + checks), `_test/nix-eval.sh` (Lima, eval + nixfmt)
- [x] Once per fleet: fleet SSH key (`nico-macbook-5-fleet`), sops admin key (`nix/keys/admins.age`)
- [x] `mini-m5pro-24g-01` (Mac mini M5 Pro, 24 GB, user `admin`) registered in `hosts.toml`
- [ ] Tailscale admin console: MagicDNS, HTTPS certificates, `tag:server`, auth key (`_docs/mac-mini-server.md` §0)
- [ ] Back up the sops admin key and the fleet key passphrase in 1Password, and verify both
- [ ] First real Mac mini: bootstrap + sign-ins + hardware acceptance tests (`_docs/mac-mini-server.md` §6)
- [ ] Bump the stable channel to 26.11 once nixpkgs/nix-darwin/home-manager branches exist

### Spec 2 — Package Migration [IMPLEMENTED on feat/nix-server-migration, pikachu pending]
- [x] Inventory: every Brewfile formula mapped to nixpkgs or `homebrew.brews` (W3)
- [x] Nix-first policy: nixpkgs → `home.packages`, rest → `homebrew.{brews,casks,masApps}` (CLAUDE.md, brew/AGENTS.md)
- [ ] pikachu: first switch (`_docs/workstation-cutover.md` §0), then the deferred casks
- [ ] `brew/Brewfile.*` löschen, `zsh/conf.d/15-brew.zsh` Generator löschen
- [ ] `homebrew.onActivation.cleanup` schrittweise eskalieren ("none" → "uninstall" → "zap")
- [ ] VM-Test + lokales Apply

### Spec 3 — Home Manager / Config Migration [IMPLEMENTED on feat/nix-server-migration, pikachu pending]
- [x] Dotfile links via Home Manager (`my.dotfiles.links`, out-of-store links into the checkout)
- [x] macOS settings → `system.defaults` (W1/W2); `_macOS/*.sh` refuse to run on nix-darwin Macs
- [ ] pikachu: `just stow-to-hm` (`_docs/workstation-cutover.md`), rehearsed in the lab
- [ ] Stow am Ende: `stow -D */` + Stow-Package aus Brewfile (bzw. Nix nach Spec 2)
- [ ] VM-Test zwischen jeder Tool-Migration

### Parallel (unabhängiges Timing)
Spec: `_planning/ideas/unified-formatter.md`
- [ ] Phase A: Standalone treefmt (vor Nix-Migration möglich)
- [ ] Phase B: treefmt-nix Integration (nach Spec 1)
- [ ] Phase C: git-hooks.nix (optional, nach Spec 2/3)

## Priority: FUTURE — Phase 4 (Dokumentation)

- [ ] README.md Überarbeitung (neue Architektur)
- [ ] Screenshots & GIFs
- [ ] Video Walkthrough
- [ ] Docker Demo GIFs
