# Workstation cutover — Stow → Home Manager (pikachu)

How the MacBook's dotfile links move from GNU Stow to Home Manager, and back. The tooling:
`_install/stow-to-hm.sh` (`just stow-to-hm` / `just hm-to-stow`), the link table
`my.dotfiles.links` in `nix/modules/home/base/dotfiles.nix`, the opt-in in `nix/hosts/pikachu.nix`,
and the activation guard `nix/modules/home/base/dotfiles-guard.sh`.

Nothing about the files changes: they stay in `~/.dotfiles` and are edited there as before. Only
the owner of the symlinks changes. Stow's links (`~/.zshrc -> .dotfiles/zsh/.zshrc`) become Home
Manager's (`~/.zshrc -> /nix/store/…-home-manager-files/.zshrc -> ~/.dotfiles/zsh/.zshrc`), and
the workstation table makes exactly the links Stow made on pikachu: whole directories where Stow
folded them, single files inside the directories that apps had created first (btop, k9s, herdr,
Zed, Cursor).

Each direction is **one command that switches and verifies**: it sets the opt-in, swaps the links,
runs `sudo /run/current-system/sw/bin/darwin-rebuild switch --flake ~/.dotfiles/nix#pikachu` — the
checkout the links point into, never a worktree — and checks the result. If anything fails before
the switch, or you press Ctrl-C, everything is put back. After the switch the result stays when it
verifies and is put back when it does not. A direction is complete only when **its own**
`darwin-rebuild switch` exited 0, its links verify **and** `/run/current-system` is the system it
built — a system that was active already proves nothing (a rerun that only removes stray links, or
the rollback of an interrupted cutover, builds the system that is active anyway). Until a switch
gets that far its journal stays ("switch pending") and the next run switches again. One run at a
time: a second run, in either direction, stops before it reads anything while the first holds the
lock — a kernel lock its switch keeps too, so even a killed script holds off the next run until its
activation has exited.

## What changes on pikachu

| | |
|---|---|
| Linked by Home Manager | zsh, git, nvim, tmux, lazygit, k9s, tuicr, hunk, worktrunk, herdr, ghostty, zed, cursor — 53 paths |
| New | `~/.config/tmux` (tmux was never stowed on pikachu) |
| Gone | Stow links without a counterpart: `~/README.md` (an older Stow run; zed ignores its README now), `~/mcp-servers.json` (the claude package; `_install/claude.sh` merges the file from the checkout), `~/.config/herdr/plugins.lock.1…3` (herdr-lazy's rotated backups) |
| Untouched | the copy-based configs — `~/.claude/settings.json`, `~/.clauth/profiles.toml`, `~/.t3/userdata` — and obsidian (a vault template, never stowed here) |

`just stow-to-hm --dry-run` prints this list for the Mac it runs on.

## 0. Prerequisites

1. The checkout `~/.dotfiles` has the `nix/` tree: check out `feat/nix-server-migration` there
   (or merge it into master once you decide to). Commit or set aside local edits first — `git
   status` must be clean, the first switch and the cutover read and edit that checkout. pikachu's
   own setup works: Homebrew, `just link`, the usual tools.
2. **Nix and the first switch, with Stow still in charge.** `nix/hosts/pikachu.nix` ships with
   `manageLinks = false`, so this switch leaves every Stow link alone:

   ```bash
   bash ~/.dotfiles/_install/bootstrap-nix.sh pikachu
   ```

   (or `bash ~/.dotfiles/bootstrap.sh --host pikachu` and answer *Y*). It installs Nix with the
   official installer and switches; afterwards the LocalHostName is `pikachu`, so `just nix-switch`
   needs no `host=` any more. From this switch on nix-homebrew owns `/opt/homebrew` (see
   [Homebrew after the switch](#homebrew-after-the-switch)) and the Dock is declarative. Should the
   switch meet a Stow link on a path Home Manager links, the guard stops it **before anything
   changes** (*"Home Manager would link through these GNU Stow links …"*) — report it, do not work
   around it.
   **Casks that are not installed yet wait for a second switch.** `my.homebrew.deferredCasks` in
   `nix/hosts/pikachu.nix` lists them (tailscale-app, vscodium, and Dia, which Homebrew would adopt).
   A new cask runs its installer during activation — tailscale-app a privileged pkg — and a
   failure there would stop the first activation after Homebrew's migration, before Home Manager.
   After the first switch went through: empty that list, commit, `just nix-switch`. If one of
   them fails then, the rest of the system is already in place; fix it or put it back on the list.
   **Before it:** give the terminal you run it from **Full Disk Access** (System Settings →
   Privacy & Security). Reduce Motion and the zoom keys are written into protected domains;
   without it the switch skips them with a WARNING. Optionally rehearse first in the lab (see
   [the end of this page](#rehearsal-in-the-lab-before-doing-it-for-real)).

   **What you will notice afterwards** (all decided, decisions log in
   `_planning/nix-research/findings-2026-11-27.md`):
   - the Mac is called `pikachu` / "Pikachu" (was Nico-MacBook-5 / "Nico MacBook (2)"): ssh
     `known_hosts`, Tailscale and T3 Code show the new name;
   - the application firewall is on, in stealth mode; macOS updates download but no longer
     install by themselves;
   - three fingers drag, swipes moved to four fingers; Finder windows open in `~/Projects`;
   - the download quarantine dialog and disk image verification are back to the macOS defaults;
   - **AeroSpace starts.** Grant it Accessibility when macOS asks, set up Raycast's Hyper key
     (`_docs/raycast-hyper-key.md`, "Include Shift" on), and **log out once**: one Space
     across all displays only applies after a logout.
3. Check: `just stow-to-hm --verify` → `OK: Stow links the dotfiles of pikachu (… Stow links;
   manageLinks = false)`. Use the Mac for a while like this if you like — nothing forces the cutover.
   From now on `just macos`, `just dock`, `just touchid-sudo`, `mkdock` and `update -d` refuse:
   nix-darwin owns those settings (`nix/modules/darwin/workstation/`). `nh darwin switch` is an
   alternative to `just nix-switch` that shows what changes.

### If the first switch fails after Homebrew's migration

nix-homebrew's `autoMigrate` removes the git checkout of the official Homebrew (bin/brew and
`Library/Homebrew`) but keeps every installed keg and cask (`Cellar`, `Caskroom`); the switch moves
the old taps to `/opt/homebrew/Library/Taps.pre-nix-<timestamp>`. A failed activation therefore
leaves `brew` missing or half set up, never your packages. Two ways on:

- **Forward (usual):** fix the reported error and run `bash ~/.dotfiles/_install/bootstrap-nix.sh
  pikachu` again — it picks the pinned first-switch `darwin-rebuild` while `/run/current-system`
  does not exist yet. The migration step is idempotent.
- **Back to the official Homebrew:** reinstall it over the prefix — the installer keeps `Cellar`
  and `Caskroom` — then put the taps back:
  `/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"`,
  `rm -rf /opt/homebrew/Library/Taps && mv /opt/homebrew/Library/Taps.pre-nix-* /opt/homebrew/Library/Taps`,
  `rm -f /opt/homebrew/.managed_by_nix_darwin`, then `brew doctor`.

## 1. Dry run

```bash
cd ~/.dotfiles
just stow-to-hm --dry-run
```

It evaluates the link table, finds every Stow link of the packages, and checks that each path will
be free for Home Manager. Anything else in the way — a real file or directory, a symlink Stow did
not make, an old `*.hm-backup` — is listed and nothing is changed; move those away (or delete them)
and run the dry run again. The plan also names the record it will write and the switch it will run.

## 2. Cutover

1. Quit Zed, Cursor and btop (they write their config files), and run the rest from one terminal
   (Ghostty is fine).
2. Hand the links over — it asks once (and sudo asks for Touch ID), then does everything:

   ```bash
   just stow-to-hm
   ```

   In order: sets `manageLinks = true` in `nix/hosts/pikachu.nix` and evaluates it, builds the
   system (`nix build`, nothing activated), records every Stow link in
   `~/.local/state/stow-to-hm/pikachu.links`, runs `stow -D` for the packages plus `claude`, removes
   the Stow links `stow -D` skips (ignored paths an older Stow run linked, like `~/README.md`),
   switches, and verifies that Home Manager owns every dotfile path and Stow none.

   | If … | then |
   |---|---|
   | a check, the build or anything before the switch fails, or you press Ctrl-C | the Stow links and the host file are put back exactly; nothing was activated |
   | the switch fails before Home Manager ran (e.g. a Homebrew bundle error) | same — back to Stow, verified. Fix the cause, then run `just stow-to-hm` again |
   | the switch fails after Home Manager linked every path, before the activation finished | the links stay (verified), the journal says *switch pending*: fix the cause, run `just stow-to-hm` again — it switches and closes the journal |
   | the terminal closes or the Mac loses power half way | see [An unfinished run](#an-unfinished-run) |

3. Open a new terminal. `just stow-to-hm --verify` says `OK: Home Manager links all 53 dotfile
   paths of pikachu …`. Spot checks: the zsh prompt and plugins, `git config user.name`, `nvim`,
   Ghostty reloads its config, Zed and Cursor keep their settings and keybindings, `herdr` starts
   with its plugins, `ls -l ~/.config/nvim` points into `/nix/store/…-home-manager-files`.
4. Commit the opt-in (the command is printed at the end), so every branch and worktree carries it:

   ```bash
   git add nix/hosts/pikachu.nix
   git commit -m "🔧 chore(nix): hand pikachu's dotfile links to Home Manager"
   ```

## 3. Living with it

- Edit configs in `~/.dotfiles` as before — the links go through to the checkout, and apps that
  write their settings (Zed, Cursor, herdr-lazy, btop) write into the checkout as before. The links
  now pass through two read-only store links on the way; a tool that resolves only one of them
  before writing would fail to save. If one does, report it (none is known).
- **New files are not picked up automatically.** Stow linked every file of a package; Home Manager
  links the table. A new config file or directory needs an entry in `my.dotfiles.links`
  (`nix/modules/home/base/dotfiles.nix`, workstation part), then `just nix-switch`.
- Stow is retired here: `just link`, `just unlink`, `just <package>` for every package Home Manager
  links a path of, `just claude` (and `make …`) and `install.sh` stop with a pointer to the table
  (`_lib/nix-guard.sh`), and `_install/claude.sh` skips `stow claude`, so `~/mcp-servers.json`
  stays gone. A package Home Manager links nothing of (`just obsidian`) still stows. Plain `stow` would refuse Home Manager's links but
  bring back stray ones — the next `just stow-to-hm` run removes and logs those.
- **Switch from a checkout that has the cutover.** `just nix-switch` applies the checkout it runs
  in. A worktree whose `nix/hosts/pikachu.nix` still says `false` would make Home Manager delete
  every dotfile link — the guard refuses that switch before it changes anything (*"This generation
  has my.dotfiles.manageLinks = false, but these dotfiles are Home Manager's links"*). Commit the
  opt-in and rebase the worktree, or switch from `~/.dotfiles`.
- Updates: `update nix` resolves pikachu in `~/.dotfiles/nix` before it touches `nix/flake.lock`,
  then switches with `sudo /run/current-system/sw/bin/darwin-rebuild`; a failure makes `update`
  exit non-zero (`git -C ~/.dotfiles restore nix/flake.lock` drops a lock that did not switch).
  `update brew` upgrades only what nix-darwin declares (below).

### Homebrew after the switch

From the first switch on, nix-homebrew owns `/opt/homebrew` (`/opt/homebrew/.managed_by_nix_darwin`):
the casks and the few formulae come from `nix/modules/darwin/workstation/homebrew.nix`, App Store
apps from `nix/hosts/pikachu.nix`, the taps are pinned in `nix/flake.lock`. Therefore:

- `HOMEBREW_BUNDLE_FILE` is nix-darwin's Brewfile (zsh no longer points it at `~/.Brewfile` or
  regenerates that file), and interactive zsh keeps Homebrew *after* the Nix profiles in `PATH`.
- `update brew` runs no `brew update` and no split-Brewfile bundle; it upgrades the outdated
  formulae and casks nix-darwin declares. Newer versions arrive with `update nix` (newer taps).
- `just brew-install`, `brew-gen`, `brew-tap`, `brew-trust`, `install` and `update` (and `make …`)
  stop with a pointer to `homebrew.nix`; `just brew-check` (read-only) checks nix-darwin's Brewfile.
- `cleanup = "none"` keeps everything the old Brewfiles installed. The fonts are Nix's now
  (`nix/modules/darwin/workstation/fonts.nix`); retire their casks once, after the switch:

  ```bash
  just retire-font-casks --dry-run   # lists each of the ten font casks: uninstall / keep / gone
  just retire-font-casks             # uninstalls exactly those whose Nix font is in /Library/Fonts/Nix Fonts
  ```

### The Dock

The Dock is declarative since the first switch (`nix/modules/darwin/workstation/dock.nix`); every
switch resets manual changes. `mkdock` / `dock` (zsh), `just dock`, `update -d` and
`_macOS/dock.sh` (with `dockutil`) are the Homebrew-only Mac's path — do not use them on pikachu any
more (the result would last until the next switch). They stay in the repo while other Macs use
them; `_test/dock-sync-test.sh` keeps `_macOS/dock-apps.sh` and `dock.nix` equal until the legacy
path is removed (together with `dockutil` from `nix/packages/workstation-cli.nix`).

## 4. Rollback

**Back to Stow, at any time:**

```bash
just hm-to-stow     # manageLinks = false, removes Home Manager's links, replays the recorded
                    # Stow links exactly, switches and verifies
just stow-to-hm --verify    # OK: Stow links the dotfiles … all N recorded ones in place
```

Before it removes anything it checks every recorded path and the directories above it: each must
stay inside `$HOME` (no symlinked directory on the way) and be free — otherwise it lists what is in
the way and changes nothing. A **fold** — a directory Stow linked whole (`~/.config/btop` on a Mac
where btop had not run before Stow) while Home Manager links files inside it — comes back too: the
record marks it, and the real directory Home Manager made there may hold nothing but Home Manager's
links (anything else, say a log btop wrote, is named; move it into the checkout or away). Those
links go, the then empty directories are removed (`rmdir` only) and the fold link is replayed. A
replay that comes back incomplete is undone (Home Manager's links return). The switch warns once per
path *"… does not link into a Home Manager generation. Skipping delete."* — expected. If the switch
fails (any exit status but 0, even after its activation), the Stow links stay (verified) with the
journal at *switch pending* — `just hm-to-stow` again switches and closes it. `--restow` also runs `stow` for the
recorded packages after the replay (new files since the cutover); a refused Stow run fails the
rollback instead of reporting success.

Commit `nix/hosts/pikachu.nix` again if the cutover had been committed.

**Do not use `sudo darwin-rebuild --rollback` to undo a cutover.** The previous generation has
`manageLinks = false`; activating it would delete every dotfile link, so the guard refuses it.
`just hm-to-stow` is the way back — it also works after a failed or interrupted run.

## 5. State and recovery

`~/.local/state/stow-to-hm/` (refused when it, or a file in it, is a symlink; every file is written
to a temporary file beside it and moved into place):

| File | |
|---|---|
| `run.lock` | one run at a time per home directory: an empty file the run holds a kernel lock (flock) on, taken before anything is read and held until the run has verified. Every process the run starts shares the lock — the switch's `tee` (and `sudo` while it waits for `darwin-rebuild`) too — so it goes only with the last of them: a killed script keeps the next run out until its activation has exited, and leaves nothing stale behind. No pid is ever read back |
| `pikachu.links` | the Stow links before the cutover, each a link or a fold (a directory linked whole), with an `# end: N entries` line. Written once per cutover → rollback cycle and never overwritten: a rerun logs links that are not in it instead. The rollback replays it exactly; `--verify` fails while Stow owns the links and one is missing or different. A new cutover from a clean, verified Stow home archives it as `pikachu.links.<UTC time>` and records anew |
| `pikachu.log` | what every run did (append-only), including stray links a rerun removed |
| `pikachu.journal` | exists only while an operation runs or its switch is pending: the direction, the phase, the side to go back to, the system active before it, plus a copy of the host file (`pikachu.host.nix.orig`) and the links the rollback removed or made |
| `pikachu.switch.log` | the transcript of the last switch |

### An unfinished run

A run that was killed (terminal closed, power lost) leaves its journal behind, and so does a run
whose switch did not finish its activation (*switch pending*). Meanwhile `just stow-to-hm --verify`
fails and names it, `update nix` and `just link` refuse to run. Then:

- `just stow-to-hm` — finishes the move to Home Manager (or takes an unfinished rollback back);
- `just hm-to-stow` — goes back to Stow (or finishes an unfinished rollback).

Either one ends with a switch and a verification; the journal closes once that run's own switch
exited 0, the links verify and the system that goes with them is active. An undo after a switch that had activated the other
side's system keeps the journal as well, until one of the two runs switches again. Should even the
recovery be unable to put something back (a path that became occupied), it says what is in the
way and keeps the journal.

## 6. The activation guard

`nix/modules/home/base/dotfiles-guard.sh` is read-only. On workstations nix-darwin runs it as the
first step of every activation (`preActivation`, `nix/modules/darwin/workstation/dotfiles-guard.nix`)
— before nix-homebrew, Homebrew, `/etc`, launchd or Home Manager — and Home Manager runs it again
as its first activation step. It stops the activation when

- a GNU Stow link into the checkout sits on a path Home Manager links, or on a directory above one
  (any module's `home.file`, before and after the cutover); or
- the generation has `manageLinks = false` while a dotfile path is still one of Home Manager's
  links (a stale checkout or worktree, `darwin-rebuild --rollback`).

A refused activation changes nothing in the home directory (the stow rehearsal proves it). Servers
never had Stow; the guard does not run there.

## Before `homebrew.onActivation.cleanup = "uninstall"`

`cleanup = "none"` keeps every Homebrew package the Brewfiles installed. Before it becomes
`"uninstall"` (or `"zap"`):

- **tart** — `_test/nix-lab.sh` needs it, it came from the abandoned `cirruslabs/cli` tap
  (`brew/Brewfile.00-taps`, `Brewfile.50-containers`), and it is declared nowhere in Nix or
  `homebrew.nix`. Declare it first (e.g. its tap and formula in `homebrew.nix`).
- **Hard-coded `/opt/homebrew` paths** in configs that would point at removed formulae:

  | Where | Uses | After an uninstall |
  |---|---|---|
  | `tmux/.config/tmux/tmux.conf:11` | `/opt/homebrew/bin/zsh` as tmux's shell | falls back to `/bin/zsh`, not Nix's zsh |
  | `zed/.config/zed/settings.json:850` | `node.path` / `npm_path` `/opt/homebrew/bin/node` | Zed loses its pinned Node (Nix has `nodejs_24`) |
  | `herdr/.config/herdr/plugins/config/jhochenbaum.hunkdiff/config.toml:27` | `bin = "/opt/homebrew/bin/hunk"` | the plugin cannot start hunk (Nix has `pkgsUnstable.hunk`) |
  | `_install/clauth-daemon.sh:66` | `/opt/homebrew/bin` in the launchd agent's PATH | harmless while clauth is elsewhere |
  | `_macOS/touchid-sudo.sh:20` | Homebrew's `pam_reattach.so` | legacy path only; `touchid.nix` covers workstations |

  `herdr/.local/bin/herdr-launch` already prefers the Nix herdr on nix-homebrew Macs.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `nix-darwin is not active here yet` | Prerequisite 2 (first switch) missing |
| `the links point into /Users/nico/.dotfiles, but this script runs from …` | Run it from `~/.dotfiles` (the `just` targets always do) |
| `… exists — Home Manager would move it to ….hm-backup` | A real file or directory where a link belongs; move it away, then retry |
| The switch stops: *"Home Manager would link through these GNU Stow links"* | A Stow link survived (or was recreated); `just stow-to-hm` removes it |
| The switch stops: *"This generation has my.dotfiles.manageLinks = false …"* | A checkout without the committed opt-in, or `darwin-rebuild --rollback`: switch from `~/.dotfiles`, or `just hm-to-stow` |
| `an unfinished cutover of pikachu (phase …)` | [An unfinished run](#an-unfinished-run) |
| `… (phase switch: the switch is pending …)` | The links verify, but the switch did not get through (it failed — any exit but 0 —, was interrupted, or did not activate their system): fix its cause (transcript `pikachu.switch.log`), run the same direction again |
| `another stow-to-hm run (pid …) is working on this home directory` | Wait for that run and any switch it started; nothing changed. The pids are the processes holding the lock — after a killed run, its switch (`tee`): the lock goes when that activation exits |
| `… cannot be recorded for the way back — nothing changed` | A Stow link whose path or target has a control character (a newline, a CR, …), which the record cannot keep: rename the file in the checkout and restow, or remove the link, then retry |
| `~/… is not one of Home Manager's links, but the Stow fold ~/… replaces its directory` (rollback) | Something was written into the directory Home Manager made where Stow had a fold: move it into the checkout (where it lives with the fold) or away |
| `the directory ~/… above it is a symlink` (rollback) | A recorded path would lead outside `$HOME`; put the real directory back, then retry |
| `… is cut short or edited` / `… is damaged` | The record was changed by hand; restore it (an archived `pikachu.links.*` or the log), never edit it |
| `*.hm-backup` files appear | Home Manager moved something out of its way — compare it with the checkout, then delete it |
| `nix/hosts/pikachu.nix sets my.dotfiles.manageLinks 2 times` | Keep exactly one opt-in line |

## Rehearsal in the lab (before doing it for real)

The `lab-workstation` Tart VM rehearses the whole thing in pikachu's order — Stow links first
(laid out like pikachu's home), a switch that must leave them alone, a `manageLinks = true` switch
that the guard must stop with every Stow link unchanged (and before nix-homebrew, Homebrew and Home
Manager ran), then the cutover script, which switches itself:

```bash
export NIX_LAB_VM=nix-lab-ws
_test/nix-lab.sh reset                                   # a fresh Mac with Nix
_test/nix-lab.sh stow-rehearsal lab-workstation          # add --rollback to rehearse the way back too
                                                         # (and --fold, --fail-switch, --fail-takeover,
                                                         # --kill-switch, --fail-rerun: see below)
_test/nix-lab.sh verify lab-workstation                  # 53-workstation-cutover.sh checks the result
```

With `--rollback` the rehearsal also hands the links back and fails unless the Stow links come back
exactly as before the cutover; `verify` then checks the Stow side. Every rehearsal switches once
more after the cutover (a plain `darwin-rebuild switch`, as `just nix-switch` would) and checks the
links did not move. `--fold` lets Stow fold `~/.config/btop` (btop had not run first), so the round
trip exercises a fold; `--fail-switch` breaks the switch of each direction once (an unknown
`/etc/zshrc` stops nix-darwin's activation before Home Manager) and checks the journal stays
*switch pending* until the retry switches. `--fail-takeover` kills a cutover right after `stow -D`
and rolls it back through such a broken switch, `--fail-rerun` reruns the cutover for a stray Stow
link (`~/mcp-servers.json`) through one: both build the system that is active anyway, and both must
stay pending until their own retry switches. `--kill-switch` SIGKILLs the cutover script while its
`darwin-rebuild switch` runs: the switch must keep the lock (a `--rollback --dry-run` is refused)
until its activation has exited, `--verify` must fail over the journal it left, and the next cutover
run finishes it. Without a VM, `just cutover-test` (part of
`just nix-test`) runs the same flows — failures, Ctrl-C at every step, killed runs, concurrent
runs, folds, pending switches, symlinked state paths, redirected directories — in throwaway homes
with a fake switch.
