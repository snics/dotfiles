# Quality audit — 2026-12-06

A review of the whole repository on `feat/nix-server-migration` (at `e10ab250`), done after the
Nix migration was built and lab-tested. Goal: find what still lowers the quality of the dotfiles,
fix what is safe to fix, and list the rest for a decision.

## How it was checked

- Four independent read-only reviews: `nix/`, the shell tooling (`_install/`, `_lib/`, `_macOS/`,
  `_test/`, `justfile`, `Makefile`), `zsh/`, and docs + CI + repo hygiene. Every finding below was
  read in the code before it went into this list; what could not be verified is marked.
- Tools: `gitleaks` over the full history, `statix` and `deadnix` over `nix/`, the offline suites
  (`cutover-test` 715, `fleet-test` 216, `server-agents-test`, `dock-sync-test`), `nix flake
  check`, ShellCheck, `zsh -n`.

**Secret scan:** 16 hits, none real. Git revisions in `cargo-tools.list`, hook paths in
`.gitconfig`, fake values in deleted NeoVim test files, and the goo.gl API key that ships inside
the public "Shorten URL" Alfred workflow (deleted in 2024, the API is shut down).

**Nix linters:** 13 style hints from `statix`, 21 unused arguments from `deadnix` (the package
lists share one signature on purpose). Nothing that changes behaviour; not worth a CI gate.

## Fixed in this pass (pushed, `51c00160` … `5a9600b2`)

| Area | What was wrong | Commit |
|---|---|---|
| `just install` | The recipe used make's `$$`; just hands that to bash as the shell's PID, so Homebrew could not be installed through `just install` or `just all`. Bootstrap and bundle also ran in two shells. | `51c00160` |
| `just macos` | Same `$$`: `CI=true just macos` never skipped and applied every setting. | `51c00160` |
| Stow dry-run | `just check`, `validate-symlinks.sh` and CI searched Stow's output for "ERROR". A conflict prints "WARNING! … would cause conflicts" and exits 1, so the check could not fail. It tests the exit status now. | `51c00160` |
| `just brew-dump` | Wrote `brew/Brewfile.dump`, which every `Brewfile.*` glob then read as a source: after one dump, `brew-cleanup` found nothing to remove. Now `brew/dump.Brewfile`. | `51c00160` |
| `dock.sh` | Emptied the Dock before checking that `dockutil` exists. | `51c00160` |
| zsh completions | `tofu` completion was tied to the Homebrew path (Nix provides it after the cutover). The `herdr` completion cache never refreshed for a Nix binary (store files have mtime 1970). | `ac86b785` |
| `.zshrc` | A second `claude-mem` alias with `/Users/nico` hard-coded shadowed the portable one. | `ac86b785` |
| Nod upgrades | `rsync` from the Nix store compared size and mtime only; all store files share one mtime, so a same-length change (an image tag) would have been skipped on the first Nod bump. `--checksum` now. | `982ea25a` |
| `fleet-apply` | The deploy lock file was world-readable; any local process could hold it and block deploys. | `982ea25a` |
| NetBIOS name | `mini-m5pro-24g-01` was cut to `MINI-M5PRO-24G-`; a second mini of the class would have had the same name. Now `MINIM5PRO24G01`, and the registry refuses duplicates. | `982ea25a` |
| Registry | `user` was not validated on the Nix side although it goes into sudoers and `sshd_config`. | `982ea25a` |
| Runbook hints | `just host-add` printed the `master` bootstrap URL (a 404 until the merge). The printed next steps left out the address `host-register` and the first deploy need. `fleet-key` writes to the MacBook user's key directory, not the server user's. `just nix-switch host=…` does not work (that is make syntax). `nix-lab.sh build` defaulted to a host that does not exist. | `a4e810c0` |
| `nix/AGENTS.md` | Four statements no longer matched the code (activation script names, layout, signed-commit rule, the pikachu rule). | `a4e810c0` |
| CI | New Nix job (flake check for every host, nixfmt, Dock sync). The cutover, fleet and server-agent suites now run on macOS. A check that every file under `nix/secrets/` is sops-encrypted. Read-only token, job timeouts. | `5a9600b2` |

All offline suites pass after these changes, every host evaluates, and the trial merge with the
uncommitted master work still conflicts in the same ten files as before.

## Needs a decision

> Decisions 1–6 were answered on 2027-01-01 and are implemented (see the decisions log in
> `nix-research/findings-2026-11-27.md`). Table 7 is still open.

Ordered by how much is at stake.

### 1. `fleet-apply` accepts any old signed commit (security)

`nix/modules/darwin/server/deploy.nix` checks two things: the commit is on some remote branch and
signed by the deploy key. It does not check that the commit is newer than what runs. 660 commits
carry that signature, and `sudo fleet-apply <sha>` is passwordless for the admin user. A process
running as that user (an agent, for example) could apply an old commit and undo a later hardening
fix. For `mini-m5pro-24g-01` no weaker commit evaluates today, because the host was registered
late; every future security fix would be reversible this way.

**Proposal:** refuse a commit that is not a descendant of the deployed one. Rollbacks then need
`sudo darwin-rebuild --rollback` with a password, which the runbook already describes.

### 2. Tailscale SSH bypasses the sshd hardening

Every server runs `tailscale up --ssh --advertise-exit-node`. The `sshd` rules (no root, only
`admin`, keys only) do not apply to Tailscale SSH: the tailnet ACL decides, and that ACL lives in
the admin console, not in this repo. An ACL rule that allows `root` would give root over the
tailnet without a trace here.

**Options:** drop `--ssh` and use the hardened sshd over the tailnet; or keep it and put the ACL
into the repo as the reference. Either way decide whether every mini should be an exit node.

### 3. A stopped Tailscale stays stopped

The "restore access" daemon handles `Running` and `NeedsLogin`, not `Stopped`. After a
`tailscale down` (a typo, an agent) the mini is off the tailnet until someone reaches it on the
LAN. **Proposal:** bring it back up in that state too.

### 4. The Colima watchdog ignores a hanging status check

`nod-up.sh` restarts Colima only when `colima status` fails twice. A timeout counts as "unknown"
and resets the counter, so a frozen VM is never restarted. Recovery in the working case takes at
least 20 minutes. **Proposal:** count a timeout as a failure. Not testable in the lab (no nested
virtualisation); the offline suite can cover the logic.

### 5. `update` on a server goes around the deploy path

`update` and `update nix` run `nix flake update` and `darwin-rebuild switch` on any Mac,
servers included, and `update system` installs macOS updates there although the server role
turns automatic installs off. **Proposal:** on a host with `fleet-apply`, both targets stop with
a pointer to `just deploy`.

### 6. Nod backups live on the same disk and fail silently

Backups go to `~/Backups/nod` on the internal SSD; a failed nightly run only writes a log line.
**Options:** an off-host copy (which target?), and a warning when the newest backup is older than
48 hours.

### 7. Smaller decisions

| Topic | Question |
|---|---|
| `settings.sh` | It renames any Mac to `pikachu` by default, and the Nix tooling now picks the host by that name. Drop the default? |
| `_install/golang.sh` | Installs `g` from `master` and appends to `~/.zshrc`; Go already comes from Homebrew and Nix. Delete it? |
| `_install/obsidian.sh` | No target calls it; it deletes the vault config before an unchecked copy and makes every note executable. Delete or repair? |
| Homebrew on servers | The brew guard only knows nix-homebrew Macs, so `make install` on a mini would install Homebrew. Refuse on every nix-darwin Mac without nix-homebrew? |
| Skill installers | `hunk-skill.sh` and `codex-marketing-skills.sh` resolve their tools through `brew --prefix`; after the cutover those come from Nix. Resolve by `command -v`, or move the links into Home Manager? |
| Claude settings on the mini | `claude/.claude/settings.json` hard-codes `/Users/nico/...` in a hook and a marketplace path; the mini's user is `admin`. Rewrite on copy? |
| Unpinned installers | The Homebrew and Nix installers, `skills@latest` and the legal-skills repo are fetched without a version. Pin the Nix installer first (it is the root of trust for every host)? |
| Zim | First shell start downloads Zim and about 25 plugin repos unpinned; if that fails, every later shell errors. Guard only, or pin, or provision through Nix? |
| Chrome for `agent-browser` | The only executable on the servers that Nix does not pin. Accept and document, or pin? |
| GitHub Actions | Third-party actions are pinned to tags. Pin to commit SHAs and let Dependabot open update PRs? |
| CI trigger | CI only runs for `master` and for PRs. Run it on every push to the branch the servers deploy from? |
| Root `AGENTS.md`, `README.md` | Both describe the repo before the migration (no mention of Nix; `PlugInstall`, `zsh/settings/`, tools that are gone). Rewrite now or after the merge? |
| `docs/` vs `_docs/` | Two documentation trees; `docs/superpowers` breaks the underscore convention. Move it under `_planning/`? |
| Large files | `_docs/macOS.png` is 10 MB; an unused Alfred screenshot is still tracked. Compress and delete? |

## Next batch (mechanical, after the master merge)

These touch files the uncommitted master work also changes, so they wait for the merge.

- `zsh/functions/update.zsh`: eight targets report success whatever the exit code (`system`,
  `mas`, `asdf`, `rust`, `nvim`, `krew`, `zsh`, the Dock step); `update plugins` reports success
  when its marketplace file is missing; `update help` runs `npx` just to print a version;
  `outdated` calls `brew` unguarded.
- zsh startup: `atuin init`, `wt config shell init`, `jj` completions and an `eza` probe fork on
  every shell start and can be cached; nine more forks (`uname`, `ps`, `ls`, `which`) have pure
  zsh replacements.
- `zsh/conf.d/75-herdr-claude-session.zsh` is dead code (`00-init.zsh` already does it).
- The Docker image does not copy `zsh/.local/bin` (`fzf-preview`, `wt-issue`), so previews fail
  there; `fzf-preview` calls `chafa` unguarded.
- `_docs/keybindings.md`: seven K9s plugin shortcuts are missing from the table.
- Six documents still name a single `brew/Brewfile` (one broken link in the README).
- `_install/rust.sh` calls `rustup-init`, which the Homebrew `rustup` keg does not ship, and
  reports success anyway.
- One list of Stow packages instead of five copies with three different contents; shared helpers
  (`die`/`info`, `is_hm_link`, `find_nix`) in `_lib/`.
- `nix/`: features declare their own log files instead of `logs.nix` listing them; options nothing
  reads (`my.host`, `my.isServer`, `my.isWorkstation`, `my.server.authorizedKeys`); a warning when
  the image's Worktrunk pin stops matching nixpkgs.
- Tests for `_install/cargo-tools.sh` and `_install/t3.sh` (both have real logic and no test).

## Suspected, not verified

- `bootstrap.sh` piped from `curl` cannot install Homebrew on a fresh Mac: the installer sees no
  TTY, goes non-interactive and needs a valid sudo timestamp that nobody created. Read in both
  sources, not executed. `bootstrap-nix.sh` handles the same situation correctly.
- `just install` bundles without tapping and trusting the third-party taps first, which Homebrew
  6 refuses according to the repo's own notes (`brew-install` does it right).
- Colima may publish container ports on all interfaces while the server firewall is off; Nod
  itself binds to 127.0.0.1.
- Log rotation renames `colima-default.log` under a process that keeps the old file open, so the
  log would stay empty after the first rotation.
- A used-up Tailscale auth key would be retried every 60 seconds without backoff.
- `update nix` looks for the cutover journal under `$XDG_STATE_HOME`, while the cutover script
  fixes `~/.local/state`.
