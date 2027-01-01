# Nix Fleet + Mac mini Server Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn `nix/` into a multi-host nix-darwin + home-manager fleet whose `server` role makes a fresh Apple Silicon Mac mini a 24/7 T3 Code + Nod host, verified by a real `darwin-rebuild switch` in a macOS VM.

**Architecture:** TOML host registry → `mkDarwin` (per-role channel: stable for servers, unstable for workstations) → `roles/{base,server,workstation}` (auto-importing `modules/darwin/<role>/*.nix` and `modules/home/<role>/*.nix`) → opt-in `features/<name>.nix` → optional `hosts/<name>.nix`. Secrets via sops-nix, gated per group by file existence.

**Tech Stack:** Nix flakes, nix-darwin (26.05 + master), home-manager (release-26.05 + master), sops-nix, Tailscale, Colima/Docker, bash (just/make), Tart (macOS lab VM), Lima (Linux eval VM).

**Spec:** `docs/superpowers/specs/2026-11-27-nix-fleet-mac-mini-server-design.md` · decisions: `_planning/nix-research/findings-2026-11-27.md`

## Global Constraints

- Every module must evaluate on **both** channels: nix-darwin `nix-darwin-26.05` + HM `release-26.05` (servers) and nix-darwin `master` + HM `master` (workstations). Master-only options are forbidden outside `roles/workstation.nix` / `modules/*/workstation/`.
- Nix code never references files outside `nix/`. Runtime paths into the checkout use `config.my.dotfiles.path` (darwin) / `config.my.dotfiles.path` (HM), absolute strings.
- No secrets, tokens or private keys in the repo, in commits, or in agent prompts. Secrets only as sops-encrypted `nix/secrets/<host>/<group>.yaml`.
- Never touch the host Mac's system (`pikachu`): no `darwin-rebuild`, no `nix` install, no `defaults write`. All Nix work runs in `_test/nix-eval.sh` (Linux, eval) or `_test/nix-lab.sh` (macOS VM, owned by the coordinator).
- Language: English for code, comments, docs, commits. Commits: gitmoji + Conventional Commits, scope `nix`, `test`, `zsh`, `install`, `just`, `docs`… (e.g. `✨ feat(nix): …`). No Co-Authored-By trailers.
- `justfile` and `Makefile` expose identical targets (update both).
- Shell scripts pass `shellcheck`. Nix files are formatted with `nixfmt` (`_test/nix-eval.sh fmt`).
- Host name rule: `^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$`.
- Server packages come from the stable channel; `claude-code`, `codex`, `agent-browser` come from `pkgsUnstable`.
- Do not change behaviour of the existing Homebrew/Stow workstation setup; zsh edits must be guards that are no-ops when Homebrew is present.

## Review Focus

- **First switch on a fresh Mac with installer-owned `/etc` files** (`/etc/nix/nix.conf`, `/etc/zshrc`, `/etc/bashrc`, nix-daemon plist): bootstrap must move them aside and the switch must succeed — pinned by the lab `reset → bootstrap` run (Task 7).
- **`darwin-rebuild switch` over SSH without Full Disk Access** (that is how `just deploy` works): activation must not abort on App Management / TCC-protected `defaults` domains — pinned by every lab switch being run over SSH (Task 0 harness) and the server check `copyApps disabled` (Task 2).
- **Server with no secrets yet** (new host before `host-register`): the switch succeeds, Nod idles, Tailscale waits for interactive login — pinned by lab-mini having no `nix/secrets/lab-mini/` (Tasks 3–5 checks).
- **Shell on a Mac without Homebrew**: `zsh -lic exit` prints no errors, `sh -lc 'command -v claude codex git'` succeeds — pinned in Task 2 checks.
- **SSH lock-out**: password auth is disabled only when at least one authorized key for the host user is configured — pinned by a Task 1 check on lab-mini (no fleet key → password auth stays enabled, warning emitted).

---

### Task 0: Flake skeleton v2, registry, test harness (coordinator)

**Files:**
- Modify: `nix/flake.nix`, `_install/nix.sh`, `justfile`, `Makefile`, `.gitignore`
- Create: `nix/hosts/hosts.toml`, `nix/lib/{default,mkDarwin,unfree,dotlib}.nix`, `nix/modules/darwin/options.nix`, `nix/modules/home/options.nix`, `nix/roles/{base,server,workstation}.nix`, `nix/modules/darwin/base/{nix,identity,users,shell,home-manager,secrets,unfree}.nix`, `nix/modules/darwin/workstation/{touchid,appearance}.nix`, `nix/modules/{darwin,home}/server/.gitkeep`, `nix/modules/home/base/default-home.nix`, `nix/features/{t3-server,nod,ai-browser}.nix` (empty stubs), `nix/pkgs/default.nix`, `nix/packages/.gitkeep`, `nix/keys/ssh/.gitkeep`, `nix/flake.lock`, `_test/nix-lab.sh`, `_test/nix-eval.sh`, `_test/lab-checks/00-base.sh`
- Delete: `nix/hosts/{pikachu,vm-test}.nix`, `nix/users/`, `nix/modules/home/migration/`, `nix/modules/home/symlinks.nix`, `nix/modules/darwin/{touchid,system-defaults}.nix`, `_test/vm-test-nix-*.sh`

**Interfaces (produced — every later task relies on these):**
- `specialArgs` / HM `extraSpecialArgs`: `inputs`, `self`, `host`, `pkgsUnstable`, `dotlib`.
- `host` = `{ name, role, user, system, channel, computerName, features, vm, sshHost, age, tailscaleRoutes, loginwindowText, dotfilesPath }` (all keys present; `age`/`loginwindowText` may be `null`).
- `dotlib.importDir : path -> [path]` (every `*.nix` except `default.nix`, sorted); `dotlib.hasSecret : host -> string -> bool`; `dotlib.secretFile : host -> string -> path` (`nix/secrets/<host>/<group>.yaml`).
- darwin options: `my.host` (readOnly), `my.dotfiles.path` (str), `my.isServer`, `my.isWorkstation` (readOnly bools). HM options: `my.dotfiles.path` (str, default from `host`).
- Role directories are auto-imported: `modules/darwin/<role>/*.nix` by `roles/<role>.nix`, `modules/home/<role>/*.nix` into `home-manager.users.<user>` (`base` for all hosts). **Add a module by adding a file — never edit the role file.**
- Overlay `nix/pkgs/default.nix`: every subdirectory `nix/pkgs/<name>/default.nix` becomes `pkgs.<name>` (applied to system pkgs and `pkgsUnstable`).
- Lab checks: `_test/lab-checks/<NN>-<area>.sh` files are sourced by `_test/nix-lab.sh verify [host]`; they call `check "<desc>" '<remote cmd>'` / `check_not …` / `check_user …` (runs via `sudo -u <host user> -i`); `$HOST` and `$HOST_USER` are set.
- Registry hosts: `pikachu` (workstation, user `nico`, computerName `Pikachu`), `lab-mini` (server, user `admin`, `vm = true`, features `t3-server nod ai-browser`).

- [ ] **Step 1:** Write `_test/lab-checks/00-base.sh` with checks: hostname = `lab-mini` (`scutil --get LocalHostName`), `/run/current-system` exists, `darwin-version --configuration-revision` runs, `nix config show experimental-features` contains `flakes`, `/etc/paths.d/` entry lists `/etc/profiles/per-user/admin/bin`, `sh -lc 'command -v nix'` succeeds, `nvram StartupMute` not set (vm host).
- [ ] **Step 2:** Run `_test/nix-lab.sh verify lab-mini` against the pristine lab → expected: FAIL (nothing applied).
- [ ] **Step 3:** Implement the skeleton per the Interfaces block and spec §5.1–5.4 (base + minimal workstation; server role = auto-import only).
- [ ] **Step 4:** `_test/nix-eval.sh eval` → expected `All hosts evaluate`; `_test/nix-lab.sh lock` writes `nix/flake.lock`.
- [ ] **Step 5:** `_test/nix-lab.sh reset && _test/nix-lab.sh bootstrap lab-mini && _test/nix-lab.sh verify lab-mini` → expected all `OK`; record every manual fix needed for the first switch (they become bootstrap logic in Task 6).
- [ ] **Step 6:** Commit (`✨ feat(nix): restructure the flake around a host registry and roles`, `✅ test(nix): add Tart lab and Lima eval harnesses`).

### Task 1: Server system modules (Codex)

**Files:** Create `nix/modules/darwin/server/{power,software-update,ssh,login-window,sudo,hardening,checks}.nix`, `nix/keys/ssh/README.md`, `_test/lab-checks/10-server-system.sh`.

**Interfaces:** Consumes Task 0. Produces: `services.openssh` enabled on servers; authorized keys read from `nix/keys/ssh/<host.user>/*.pub` (pure `builtins.readDir`); `my.server.authorizedKeys` (list of str, readOnly) for other modules.

- [ ] **Step 1:** Write `10-server-system.sh` checks: `pmset -g` shows `sleep 0`, `disksleep 0`, `powernap 0`; `systemsetup -getrestartpowerfailure` On (skip on vm: print SKIP); `/Library/Preferences/com.apple.SoftwareUpdate` has `AutomaticallyInstallMacOSUpdates = 0`, `AutomaticDownload = 1`, `CriticalUpdateInstall = 1`; `sudo sshd -T` has `permitrootlogin no`, `allowusers admin`, and (lab-mini has no keys) `passwordauthentication yes`; `/etc/sudoers.d/` grants NOPASSWD only for `darwin-rebuild`; `defaults read /Library/Preferences/com.apple.loginwindow GuestEnabled` = 0; `infocmp xterm-ghostty` succeeds; activation output contains the FileVault/auto-login warning text on lab-mini.
- [ ] **Step 2:** `_test/nix-eval.sh eval` passes before writing modules (baseline).
- [ ] **Step 3:** Implement: power (`power.restartAfterPowerFailure/restartAfterFreeze`, `power.sleep.{computer,harddisk} = "never"`, `power.sleep.display = 10`, `networking.wakeOnLan.enable`, `pmset -a powernap 0 tcpkeepalive 1` in `system.activationScripts.postActivation` via `lib.mkAfter`, skipped when `host.vm`); software update (`CustomSystemPreferences."/Library/Preferences/com.apple.SoftwareUpdate"` keys from spec §5.4 + `system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false`); ssh (`services.openssh.enable`, `extraConfig`: `PermitRootLogin no`, `KbdInteractiveAuthentication no`, `AllowUsers <user>`, `PasswordAuthentication no` **only if** keys exist, else a `warnings` entry); login window (`GuestEnabled = false`, `LoginwindowText` from `host.loginwindowText` or `"<name> · managed by ~/.dotfiles (nix-darwin)"`, `DisableConsoleAccess = true`); sudo (`security.sudo.extraConfig` with NOPASSWD for `/run/current-system/sw/bin/darwin-rebuild` for `host.user`); hardening (`environment.enableAllTerminfo = true`, `documentation.enable = false`, `networking.applicationFirewall.enable = false` explicitly, comment why); checks (postActivation prints `WARNING:` lines if FileVault is on or `autoLoginUser` is unset — never fails).
- [ ] **Step 4:** `_test/nix-eval.sh eval` → `All hosts evaluate`; `shellcheck _test/lab-checks/10-server-system.sh`; `_test/nix-eval.sh fmt`.
- [ ] **Step 5:** Commit on your branch: `✨ feat(nix): add the server system baseline (power, updates, ssh, login window)`.

### Task 2: Home Manager base, server packages, dotfile links, zsh without Homebrew (Codex)

**Files:** Create `nix/packages/{core-cli,shell,git,dev,ai,security}.nix`, `nix/modules/home/base/{packages,dotfiles,zsh-env}.nix`, `nix/modules/home/server/{packages,apps}.nix`, `_test/lab-checks/20-home.sh`. Modify (guards only): `zsh/.zshrc`, `zsh/.zimrc`, `zsh/conf.d/*.zsh` that assume Homebrew, `zsh/.zprofile`; `nix/lib/unfree.nix` (append only).

**Interfaces:** Consumes Task 0. Produces: package list files with signature `{ pkgs, pkgsUnstable, lib }: [ derivation ]`; `nix/packages/ai.nix` provides `claude-code` and `codex` from `pkgsUnstable` (Task 3 relies on them being on PATH); HM option `my.dotfiles.links` (attrsOf str: `"<target relative to $HOME>" = "<path relative to repo root>"`) rendered with `config.lib.file.mkOutOfStoreSymlink "${config.my.dotfiles.path}/<path>"`.

- [ ] **Step 1:** Write `20-home.sh` checks (as `admin`): `zsh -lic exit` produces empty stderr; `sh -lc 'command -v git rg fd fzf bat eza zoxide atuin starship nvim tmux lazygit jq yq gh node pnpm bun uv python3 go claude codex herdr wt hunk tuicr'` succeeds; `~/.zshrc`, `~/.config/nvim`, `~/.config/git` (or `~/.gitconfig`), `~/.config/tmux`, `~/.config/lazygit`, `~/.config/herdr`, `~/.config/worktrunk`, `~/.config/starship.toml`, `~/.config/atuin` are symlinks resolving into `/Users/admin/.dotfiles/`; `git config --global --get user.name` returns a value; no `*.hm-backup` files in `~`.
- [ ] **Step 2:** Map the server cut (findings §5 "Server-role cut", Brewfiles `10-cli-core`, `20-dev-tools`, `30-git`, `65-ai`, `80-misc` atuin/bats-core) to nixpkgs attribute names on **26.05** (verify each with `_test/nix-eval.sh run "nix eval --raw path:$PWD/nix#darwinConfigurations.lab-mini.pkgs.<attr>.name"` or by instantiating); drop what doesn't exist with a comment listing it.
- [ ] **Step 3:** Implement packages (base = shell/core/git for every host, server = dev/ai/security extras), `dotfiles.nix` (links for Stow packages `zsh git nvim tmux lazygit k9s tuicr hunk worktrunk herdr` honouring each package's `.stow-local-ignore`; directories linked whole like Stow folding; `claude/` excluded — copy-based), `server/apps.nix` (`targets.darwin.copyApps.enable = false`, `targets.darwin.linkApps.enable = false` where the options exist on 26.05), zsh guards (Homebrew blocks only when `brew` exists; no hard-coded `/opt/homebrew` without existence check; `15-brew.zsh` generator no-op without brew; zim `homebrew` module skipped without brew).
- [ ] **Step 4:** `_test/nix-eval.sh eval`; `bash -n`/`zsh -n` every touched zsh file; on the host run `zsh -lic exit` to prove pikachu still loads cleanly.
- [ ] **Step 5:** Commit: `✨ feat(nix): add server packages and Home Manager dotfile links` and `🐛 fix(zsh): guard Homebrew-specific setup for Nix-only Macs`.

### Task 3: Tailscale, T3 Code server, clauth, AI browser (Codex)

**Files:** Create `nix/modules/darwin/server/tailscale.nix`, `nix/features/t3-server.nix` (+ helpers under `nix/features/t3-server/`), `nix/pkgs/clauth/default.nix`, `nix/modules/home/server/clauth.nix`, `nix/features/ai-browser.nix`, `_test/lab-checks/30-tailscale-t3.sh`.

**Interfaces:** Consumes Tasks 0 + 2 (`claude`, `codex` on PATH). Produces: `pkgs.clauth`; HM launchd agent label `com.dotfiles.clauth-daemon`; Tailscale Serve ports: T3 → `https:443`, Nod → `https:8443` (Task 4 uses 8443); script `tailscale-ready` (in `environment.systemPackages`) that exits 0 when tailscaled is logged in.

- [ ] **Step 1:** Write `30-tailscale-t3.sh` checks: `launchctl print system/com.tailscale.tailscaled` shows `state = running` and KeepAlive; `tailscale version` matches the stable pkg; `sudo tailscale status` reports `NeedsLogin` (no secrets in lab) without error exit from activation; `~/.local/bin/t3` (or the installer's path) reports the pinned version; T3 service plist exists (`~/Library/LaunchAgents/com.t3tools.t3code.service.plist`); `clauth --version` works; `launchctl print gui/$(id -u)/com.dotfiles.clauth-daemon` exists; `agent-browser --version` works.
- [ ] **Step 2:** Research before coding (record findings as comments): T3 `install.sh` (`curl -fsSL https://t3.codes/install.sh`) — install path, `T3CODE_CHANNEL=nightly`, `T3CODE_VERSION` pinning, idempotency; `t3 service install` and how its PATH is captured (`claude`/`codex` must resolve via `sh -lc`); how the service exposes Tailscale HTTPS (`t3 serve --tailscale-serve`, service.env keys); clauth at rev `df5410c6c51f878cef8a65e63936c79e5ad4740f` (`Cargo.lock`, macOS frameworks needed).
- [ ] **Step 3:** Implement: Tailscale (`services.tailscale.enable`; `launchd.daemons.tailscaled.serviceConfig.KeepAlive = true`; postActivation guard for nix-darwin #1688 that `launchctl bootstrap`s the daemon if unloaded; if `dotlib.hasSecret host "tailscale"` → sops secret `tailscale/authkey` and an idempotent `tailscale up --auth-key=file:… --ssh --advertise-exit-node --advertise-routes=<host.tailscaleRoutes> --hostname=<host.name>`; always an idempotent `tailscale set --ssh --advertise-exit-node …` when logged in; never fail activation when logged out). T3 (`t3-server` feature: HM activation installs the pinned nightly if missing/different, then `t3 service install` if the service is absent; publishes HTTPS 443 when Tailscale is ready; pin lives in one `let` at the top of `t3-server.nix`). clauth package (`rustPlatform.buildRustPackage`, `fetchFromGitHub`, `cargoHash` computed in the eval VM via a failing build of the vendor FOD) + HM agent (wrapper waits for `~/.clauth/profiles/*`, then `exec clauth daemon --standby`; env `CLAUTH_NO_UPDATE=1`, PATH with Nix profiles; `KeepAlive`, `ThrottleInterval = 30`, logs in `~/Library/Logs/clauth-daemon.log`). ai-browser (`pkgsUnstable.agent-browser`; HM activation runs `agent-browser install` once if its Chrome is missing, `|| true`).
- [ ] **Step 4:** `_test/nix-eval.sh eval`; build the clauth vendor FOD in the eval VM to confirm `cargoHash`; `shellcheck` all scripts; `_test/nix-eval.sh fmt`.
- [ ] **Step 5:** Commit: `✨ feat(nix): add Tailscale, the T3 Code server and clauth for servers` and `✨ feat(nix): add the ai-browser feature`.

### Task 4: Nod on Colima (Codex)

**Files:** Create `nix/features/nod.nix` (+ `nix/features/nod/{nod-up.sh,nod-backup.sh}`), `_test/lab-checks/40-nod.sh`.

**Interfaces:** Consumes Tasks 0, 3 (Tailscale Serve port 8443, `tailscale-ready`). Produces: Nod source at `~/.local/share/nod/src` (pinned tag), env at `~/.local/share/nod/env/{.env,runtime.env}`, agents `com.dotfiles.nod-up` and `com.dotfiles.nod-backup`, Colima profile `default`.

- [ ] **Step 1:** Write `40-nod.sh` checks: `colima` and `docker` on PATH with `docker compose version` and `docker buildx version` working; `~/.colima/default/colima.yaml` has `vmType: vz`, `memory: 8`, `cpu: 4`, a single read-only mount of the Nod dir, docker `log-driver: local`; the colima LaunchAgent has `KeepAlive` = `{SuccessfulExit = false}` and `ThrottleInterval = 60`; `~/.local/share/nod/src/deployment/self-host/compose.yaml` exists and matches the pinned tag; `nod-up` and `nod-backup` agents are loaded; `nod-up` log says it is waiting for secrets (lab has none) and exits 0; no `~/.local/share/nod/env/.env` exists.
- [ ] **Step 2:** Read Nod at tag `nod-v0.10.1` (`deployment/self-host/{compose.yaml,setup.sh,install.sh,backup.sh,restore.sh}`, `docs/src/content/docs/deploy/{mac-mini.md,self-host.mdx,server-operations.md}`) and findings §12; note required env keys.
- [ ] **Step 3:** Implement: Colima via HM `services.colima` (profile `default`: `isActive`, `isService`, `setDockerHost`, settings `vmType = "vz"`, `mountType = "virtiofs"`, `runtime = "docker"`, `cpu = 4`, `memory = 8`, `disk = 120`, `mounts = [{ location = <src>/deployment/self-host; writable = false; }]`, docker `log-driver = "local"`, `log-opts = { max-size = "10m"; max-file = "3"; }`); override its agent `KeepAlive = { SuccessfulExit = false; }`, `ThrottleInterval = 60`; `pkgs.docker` (+ compose/buildx plugins) and `colima` in packages; source via `fetchFromGitHub` (tag pinned, hash), synced to `~/.local/share/nod/src` by HM activation when the version marker differs (`rsync --delete`, writable copy); env from sops group `nod` (`env` = full `.env`, owner = user, mode 0400) linked to `~/.local/share/nod/env/.env` only if `dotlib.hasSecret host "nod"`; `nod-up.sh` (wait/wake dockerd up to 10 min; exit 0 with "waiting for secrets" if no `.env`; write `runtime.env` with `NOD_PUBLIC_URL=https://<tailscale DNSName>:8443` when Tailscale is ready; `docker compose --env-file .env --env-file runtime.env build` when the version marker changed; `up -d --wait --wait-timeout 600`; if `curl -fsS http://127.0.0.1:4310/` fails → `up -d --force-recreate server`; ensure `tailscale serve --bg --https=8443 http://127.0.0.1:4310`; lock file shared with backup) as agent `RunAtLoad` + `StartInterval = 300`; `nod-backup.sh` nightly 03:30 via `StartCalendarInterval` running `backup.sh` into `~/Backups/nod/<timestamp>` keeping 7, skipped without `.env`.
- [ ] **Step 4:** `_test/nix-eval.sh eval`; `shellcheck nix/features/nod/*.sh _test/lab-checks/40-nod.sh`; `_test/nix-eval.sh fmt`.
- [ ] **Step 5:** Commit: `✨ feat(nix): add the nod feature (Colima, pinned self-host stack, watchdog, backups)`.

### Task 5: Fleet operations — secrets, host lifecycle, deploy (coordinator, parallel to 1–4)

**Files:** Create `nix/keys/admins.age` (public recipients, may start empty with a comment), `_install/fleet.sh` (subcommands below), `_install/bootstrap-nix.sh`; modify `justfile`, `Makefile`, `.gitignore`.

**Interfaces:** Produces just/make targets `host-add name role user features`, `host-register host [address]`, `deploy host`, `secrets-init`, `secrets-edit host group`, `nod-secrets host`, `fleet-key`, `sops-config`, plus `nix-switch host=` (local), `nix-check`, `nix-update`, `nix-fmt`, `lab-*`, `eval`.

- [ ] **Step 1:** Write `_test/fleet-test.sh` (runs on the host, no network): `host-add` appends a valid table and rejects bad names/duplicates/unknown roles/unknown features; `sops-config` renders `.sops.yaml` with one creation rule per host (`nix/secrets/<host>/.*\.yaml$`) containing admin recipients + host `age`; `host-register` with a fixture `ssh-keyscan` output writes the derived `age` key.
- [ ] **Step 2:** Run it → FAIL.
- [ ] **Step 3:** Implement `_install/fleet.sh` (bash; TOML edits with small awk/python3 helpers, no new deps beyond `sops`, `age`, `ssh-to-age` which are invoked via `nix run nixpkgs#…` when absent) and `bootstrap-nix.sh <host> [--branch b] [--repo url]` (CLT install, clone `~/.dotfiles`, official Nix installer, move installer-owned `/etc` files to `*.before-nix-darwin` (list from Task 0 Step 5), first switch with `packages.aarch64-darwin.darwin-rebuild{,-stable}` per channel, print host age key + next steps).
- [ ] **Step 4:** `_test/fleet-test.sh` → PASS; `shellcheck`; `just --list` and `make help` show the same targets.
- [ ] **Step 5:** Commit: `✨ feat(install): add fleet tooling (host registry, sops, deploy, bootstrap)`.

### Task 6: Integration in the lab (coordinator)

- [ ] **Step 1:** Merge Tasks 1–4 branches into `feat/nix-server-migration`; resolve conflicts.
- [ ] **Step 2:** `_test/nix-eval.sh eval && _test/nix-lab.sh lock`.
- [ ] **Step 3:** `_test/nix-lab.sh reset`, then run `_install/bootstrap-nix.sh lab-mini` inside the lab (from the synced copy) → first switch succeeds.
- [ ] **Step 4:** `_test/nix-lab.sh verify lab-mini` → every check `OK` (documented SKIPs only for vm-only limits: Colima start, power-failure restart).
- [ ] **Step 5:** Second `_test/nix-lab.sh switch lab-mini` is a no-op apart from activation output; `darwin-rebuild --rollback` then switch again works.
- [ ] **Step 6:** Commit fixes.

### Task 7: Independent review + docs (Codex review, coordinator docs)

- [ ] **Step 1:** Codex (best model, max effort) reviews `git diff master...HEAD -- nix _install _test justfile Makefile zsh` against spec + this plan + Review Focus; findings fixed and re-verified in the lab.
- [ ] **Step 2:** Docs: `nix/AGENTS.md` (structure, how to add a host/feature/module, channel rules, testing), root `CLAUDE.md` (nix/ row, links), `_planning/TODO.md` (Phase 3 status), runbook `_docs/mac-mini-server.md` (spec §5.8 + §7 in executable steps), spec status line.
- [ ] **Step 3:** Final lab run (Task 6 Steps 3–4) → all OK; commit; notify the user.
