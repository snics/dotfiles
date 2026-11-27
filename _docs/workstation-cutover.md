# Workstation cutover — Stow → Home Manager (pikachu)

How the MacBook's dotfile links move from GNU Stow to Home Manager, and back. The tooling:
`_install/stow-to-hm.sh` (`just stow-to-hm` / `just hm-to-stow`), the link table
`my.dotfiles.links` in `nix/modules/home/base/dotfiles.nix`, the opt-in in `nix/hosts/pikachu.nix`.

Nothing about the files changes: they stay in `~/.dotfiles` and are edited there as before. Only
the owner of the symlinks changes. Stow's links (`~/.zshrc -> .dotfiles/zsh/.zshrc`) become Home
Manager's (`~/.zshrc -> /nix/store/…-home-manager-files/.zshrc -> ~/.dotfiles/zsh/.zshrc`), and
the workstation table makes exactly the links Stow made on pikachu: whole directories where Stow
folded them, single files inside the directories that apps had created first (btop, k9s, herdr,
Zed, Cursor).

## What changes on pikachu

| | |
|---|---|
| Linked by Home Manager | zsh, git, nvim, tmux, lazygit, k9s, tuicr, hunk, worktrunk, herdr, ghostty, zed, cursor — 53 paths |
| New | `~/.config/tmux` (tmux was never stowed on pikachu) |
| Gone | Stow links without a counterpart: `~/README.md` (zed's ignore list misses READMEs), `~/mcp-servers.json` (the claude package; `_install/claude.sh` merges the file from the checkout), `~/.config/herdr/plugins.lock.1…3` (herdr-lazy's rotated backups) |
| Untouched | the copy-based configs — `~/.claude/settings.json`, `~/.clauth/profiles.toml`, `~/.t3/userdata` — and obsidian (a vault template, never stowed here) |

`just stow-to-hm --dry-run` prints this list for the Mac it runs on.

## 0. Prerequisites

1. The workstation branch is merged into the checkout `~/.dotfiles` (master), and pikachu's own
   setup works: Homebrew, `just link`, the usual tools.
2. **Nix and the first switch, with Stow still in charge.** `nix/hosts/pikachu.nix` ships with
   `manageLinks = false`, so this switch leaves every Stow link alone:

   ```bash
   bash ~/.dotfiles/_install/bootstrap-nix.sh pikachu
   ```

   (or `bash ~/.dotfiles/bootstrap.sh --host pikachu` and answer *Y*). It installs Nix with the
   official installer and switches; afterwards the LocalHostName is `pikachu`, so `just nix-switch`
   needs no `host=` any more. Should Home Manager meet a Stow link on its way (a module writing below
   a Stow-linked directory), the switch stops with *"Home Manager would link through these GNU Stow
   links …"* before it changes anything — report it, do not work around it.
3. Check: `just stow-to-hm --verify` → `OK: Stow links the dotfiles of pikachu (… Stow links;
   manageLinks = false)`. Use the Mac for a while like this if you like — nothing forces the cutover.

## 1. Dry run

```bash
cd ~/.dotfiles
just stow-to-hm --dry-run
```

It evaluates the link table, finds every Stow link of the packages, and checks that each path will
be free for Home Manager. Anything else in the way — a real file or directory, a symlink Stow did
not make, an old `*.hm-backup` — is listed and nothing is changed; move those away (or delete them)
and run the dry run again.

## 2. Cutover

1. Quit Zed, Cursor and btop (they write their config files), and run the rest from one terminal
   (Ghostty is fine). Between the next two commands, new shells start without your dotfiles.
2. Hand the links over — it asks once, then builds the system with Home Manager links first:

   ```bash
   just stow-to-hm
   ```

   In order: sets `manageLinks = true` in `nix/hosts/pikachu.nix` (and evaluates it), builds the
   system (`nix build`, nothing activated), records every Stow link in
   `~/.local/state/stow-to-hm/pikachu.links`, runs `stow -D` for the packages plus `claude`, removes
   the Stow links `stow -D` skips (btop's theme links — zsh's `themes/*` ignore hides them from
   Stow), and checks that no Stow link is left. If any step fails, it puts the Stow links and the
   host file back and stops.
3. Switch right away:

   ```bash
   just nix-switch
   ```

4. Verify, then open a new terminal:

   ```bash
   just stow-to-hm --verify    # OK: Home Manager links all 53 dotfile paths of pikachu …
   ```

   Spot checks: the zsh prompt and plugins, `git config user.name`, `nvim`, Ghostty reloads its
   config, Zed and Cursor keep their settings and keybindings, `herdr` starts with its plugins,
   `ls -l ~/.config/nvim` points into `/nix/store/…-home-manager-files`.
5. Commit the opt-in (the command is printed at the end of step 2):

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
- Do not run `just link`, `just <package>` or `stow` any more. Stow refuses to replace Home
  Manager's links, but it would bring back the stray links. `_install/claude.sh` still runs
  `stow claude` when Stow is installed, which recreates `~/mcp-servers.json` (harmless; the next
  cutover check lists it).
- Updates: `update nix` (newer flake inputs + switch), alongside the other `update` targets.

## 4. Rollback

**Back to Stow, at any time:**

```bash
just hm-to-stow     # manageLinks = false, removes Home Manager's links, restores the recorded
                    # Stow links, then `stow` for those packages (picks up new files)
just nix-switch     # the generation drops the links; it warns once per path:
                    # "… does not link into a Home Manager generation. Skipping delete." — expected
just stow-to-hm --verify    # OK: Stow links the dotfiles …
```

Commit `nix/hosts/pikachu.nix` again if the cutover had been committed. A rollback that stops
half way says so; running it again is safe.

**Emergency, right after a bad cutover switch** (for example, the switch itself failed):

```bash
sudo darwin-rebuild --rollback    # the previous generation, without Home Manager's links
just hm-to-stow                   # Stow links back, manageLinks = false in the checkout
```

`darwin-rebuild --rollback` alone is not enough: the checkout still says `manageLinks = true`, so
the next switch would cut over again — `just hm-to-stow` sets it back.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `nix-darwin is not active here yet` | Prerequisite 2 (first switch) missing |
| `the links point into /Users/nico/.dotfiles, but this script runs from …` | Run it from `~/.dotfiles` (the `just` targets always do) |
| `… exists — Home Manager would move it to ….hm-backup` | A real file or directory where a link belongs; move it away, then retry |
| The switch stops: *"Home Manager would link through these GNU Stow links"* | A Stow link survived (or was recreated, e.g. by `just link`); `just stow-to-hm` removes it |
| `*.hm-backup` files appear | Home Manager moved something out of its way — compare it with the checkout, then delete it |
| `nix/hosts/pikachu.nix sets my.dotfiles.manageLinks 2 times` | Keep exactly one opt-in line |

## Rehearsal in the lab (before doing it for real)

The `lab-workstation` Tart VM rehearses the whole thing in pikachu's order — Stow links first
(laid out like pikachu's home), a switch that must leave them alone, the cutover script, a switch:

```bash
export NIX_LAB_VM=nix-lab-ws
_test/nix-lab.sh reset                                   # a fresh Mac with Nix
_test/nix-lab.sh stow-rehearsal lab-workstation          # add --rollback to rehearse the way back too
_test/nix-lab.sh verify lab-workstation                  # 53-workstation-cutover.sh checks the result
```

With `--rollback` the rehearsal also hands the links back and fails unless the Stow links come back
exactly as before the cutover; `verify` then checks the Stow side.
