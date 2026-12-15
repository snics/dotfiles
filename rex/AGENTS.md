# rex — Agent Instructions

Stow package for [Rex](https://www.superlogical.com/rex) (`~/.config/rex/`), the terminal +
multiplexer that replaced **Ghostty + herdr** on 2026-12-15 (and clauth went with them). Rex.app is
a terminal built on the libghostty core with a client/server multiplexer: the **Rex server** owns
sessions, windows (tabs) and blocks (panes) and keeps them alive with no window open; Rex.app, Rex
for iOS and the `rex` CLI are clients. Docs: <https://www.superlogical.com/rex/docs/>
(`/rex/docs/llms-full.txt` is the whole set in one file — fetch that instead of crawling).

## Decisions (with Nico, 2026-12-15)

| Topic | Decision |
|---|---|
| Terminal | Rex only. Ghostty, herdr, herdrctx, herdr-lazy and clauth are gone — never re-add them. |
| Keys | Rex's own `Cmd` defaults for tabs/panes/sessions; custom actions behind the launcher prefix **`Cmd+B`** (Cmd never reaches the terminal, so `Ctrl+B` stays with NeoVim, the shell and tmux). `Ctrl+h/j/k/l` nvim-aware navigation, `Alt+Shift+h/j/k/l` resize. |
| Popups | lazygit, tuicr, yazi, btop, k9s, scratch shell. Nothing else from the herdr plugin set was wanted. |
| Project sessions | One session per repo; a new one asks Codex/Claude Code and opens tab `agent` (agent + live `hunk diff`) and tab `shell`. Rex has no diff viewer; hunk is the review surface. |
| Resume | Agents resume only under `~/Projects` and `~/.dotfiles`; `--dangerously-skip-permissions` is dropped on resume. |
| Look | Own Catppuccin Mocha theme (`themes/`), Lilex Nerd Font 16, underline cursor, left Option = Alt, notifications + Dock badge + sounds for agents. |
| Mac minis | Get Rex.app (Nix branch); `hosts.lua` declares the mini (off until it runs) and `Cmd+B Shift+M` opens a session on a host. |
| Status | Long runs report to Rex with `rex-status` (Program Status Protocol): `update` (incl. `blocked` at its y/N prompts), Docker builds; a done/failed run shows on its tab, the Dock badge and as a notification. |
| Session names | Agents name their Rex session after their task (`rex skill setup --session-naming`). |
| Onboarding migration | Rex's "migrate my terminal setup" prompt is not run: it writes herdr's Ctrl+B sequences into `init.lua`. Checked by hand instead — iTerm2's keys are Rex defaults already; `Cmd+K` stays the session picker (clear with `clear`), `Cmd+Z` stays unbound. |
| Quick Terminal | Drop-down terminal over any app; its global shortcut is recorded in Rex.app (Settings → Interface → Quick Terminal) — no API for it. |
| Branches | Implemented twice: on master (Stow, usable now) and on `feat/nix-server-migration` (Nix). Keep both in sync until the Nix branch lands. |

## Where everything lives

| What | Where | Notes |
|---|---|---|
| App + `rex` CLI | cask `rex-app` (`brew/Brewfile.65-ai`; Nix branch: `homebrew.nix`) | The cask links `rex` and generates zsh completions (`_rex` in Homebrew's site-functions). Rex.app updates itself (Sparkle). The Homebrew **formula** `rex` is an unrelated tool (rexify.org) — never add it. |
| Server config | `rex/.config/rex/*.lua` → `~/.config/rex` | Stow folds the directory (`just rex`); the Nix branch links it whole (`mirror "rex" [ ".config/rex" ]`). Rex writes nothing into it. |
| Theme | `rex/.config/rex/themes/catppuccin-mocha-dotfiles` | Ghostty theme format; imported by `apply-settings.lua` (`client.theme.import`). |
| App settings | `rex/.config/rex/scripts/apply-settings.lua` | Client settings, **not** settable from `init.lua`. `just rex-settings`; needs Rex.app → Settings → General → **Remote Control**. The app stores them in `~/Library/Preferences/com.superlogical.rex.plist` (undocumented keys — don't write the plist). |
| Agent skill + hooks | `rex skill setup` → `~/.claude/skills/rex`, `~/.agents/skills/rex`, SessionStart hooks in `~/.claude/settings.json` and `~/.codex/hooks.json` | `just rex-setup` / `update rex`. `claude/.claude/settings.json` carries the same hook so `just claude-sync` round-trips. Codex asks once to approve it (`/hooks`). |
| State | `~/Library/Application Support/rex`, `…/com.superlogical.rex` | Server socket, hosts, session store. Never version it. |

## Config layout (`rex/.config/rex/`)

| File | Role |
|---|---|
| `init.lua` | Entry point; only `require`s the modules below. |
| `util.lua` | Focused pane's cwd / foreground process, `popup()` (floating layer), `split()`. Runs tools through `zsh -lic`: Rex starts commands with the **login** environment, and Homebrew/krew/Nix PATH only comes from `~/.zshrc`. |
| `actions.lua` | Custom actions (palette categories Popups, Projects, Worktrees, Review, Agents, Editors). |
| `keys.lua` | `Cmd+B` launcher bindings; comment lists the Rex defaults the setup relies on. |
| `navigation.lua` | `Ctrl+h/j/k/l`: passed through while nvim is in the foreground, else Rex focus. `Alt+Shift+h/j/k/l`: Rex pane resize. |
| `resume.lua` | Session-restore trust rules. |
| `hosts.lua` | Other Rex servers (`rex.host{}`); the mini is prepared behind `MINI_READY`. |
| `themes/` | Theme files for `client.theme.import`. |
| `scripts/apply-settings.lua` | `rex do` script, never `require`d by `init.lua`. |

Work loop: edit → `rex config check` (no server needed, exit 1 on errors) → `rex config reload`
(or `Cmd+B Shift+R`) → `rex keymap` (the running server's merged keymap; a misspelled *client*
action only shows up here or as an app warning, never in `config check`).

## Rules

- **`_docs/keybindings.md` mirrors `keys.lua` / `navigation.lua`** (cheatsheet sync rule in the
  root `CLAUDE.md`). NeoVim's half of the navigation is `nvim/.config/nvim/lua/plugins/smart-splits.lua`
  (at its edge it runs `rex focus <dir>`) — change both sides together.
- **Don't rebind Rex defaults** unless asked; new custom actions get a `Cmd+B` key. Free `Cmd`
  letters (neither Rex nor macOS): `B` (the prefix), `E I J L O S U`.
- **Load time has no client.** `rex.session.*`, `rex.client.*`, `rex.ui.*` and `rex.exec` only work
  inside an action's `run` or a key function; `rex.set` only at load time.
- **A key either runs an action or starts a sequence** — never bind `cmd+b` itself.
- **Shortcuts set in the app win over `init.lua`.** If a binding does nothing, check the app's
  Change Shortcut… list before debugging Lua.
- **Never pass user text into `util.zsh()` unvalidated** — it is a shell string (`worktree_new`
  validates the branch name for that reason).
- **`rex skill setup` must target `~/.claude`.** Agent sessions (T3 Code) export their own
  `CLAUDE_CONFIG_DIR`; `_install/rex.sh` pins it.
- **Inside Rex panes `REX_BLOCK` is set** (plus `TERM_PROGRAM=rex`, `OSC7577_TOKEN` for the resume
  protocol). zsh keys on it to scrub leaked agent markers when the pane's parent is the Rex server
  (`00-init.zsh`); the scratch popup sets `REX_POPUP=1` (`50-keybindings.zsh`).

## Machine cleanup of the old stack

- `just herdr-remove` (dry run) / `just herdr-remove --yes` — stops herdr sessions (their panes
  exit), archives their state, removes herdr/herdrctx/the tap, `~/.config/herdr`, caches, the
  herdr agent-state hooks, the Stow links into `herdr/` and `ghostty/`, and the Ghostty cask. Run
  from a Rex pane, only when Nico says Rex is ready.
- `just clauth-remove` (dry run) / `--yes` — unloads the clauth launchd daemon, removes its MCP
  server and Claude plugin from every Claude home (`~/.claude`, T3 homes), the cargo binary and
  `~/.clauth` (archived first).

## Nix (`feat/nix-server-migration`)

- **Workstations:** `homebrew.casks` has `"rex-app"` (no `ghostty`); Home Manager links
  `.config/rex`; the Dock shows Rex.app (`dock.nix` ↔ `_macOS/dock-apps.sh`, kept in sync by CI).
  After a fresh switch run `just rex-setup` and `just rex-settings` once — imperative on purpose
  (they talk to the running app/server).
- **Servers (Mac minis):** feature `rex` (`nix/features/rex.nix`, on in `hosts.toml`). Servers have
  no Homebrew, so Nix fetches the pinned DMG and a login agent installs Rex.app into `~/Applications`
  and starts it hidden; its bundled server (`rex server install` is Linux/Windows only) hosts
  persistent agent sessions the MacBook reaches with `rex hosts add …` over SSH/Tailscale. Sparkle
  updates are off — bump `version`/`build`/`hash` in the feature and deploy. `.config/rex` is
  linked on servers too (shared table), since the server reads it.
- **Linux (future hosts, devenv image):** vendor flake per channel,
  `https://pkgs.superlogical.com/rex/nix/stable.tar.gz` (`nixosModules.default`:
  `services.rex.enable`; `homeManagerModules.default`: `programs.rex.enable`, `services.rex.enable`).
  Add it as a flake input only when a Linux host actually runs a Rex server; nixpkgs has no Rex.

## Program status in scripts

`zsh/.local/bin/rex-status` speaks the [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status)
(OSC 7501, written to `/dev/tty`, a no-op outside Rex):

- `rex-status <idle|working|done|blocked|error|clear> [message]`
- `rex-status run [--app NAME] -- COMMAND…` — working while it runs, then done/error by exit code.

Use it for anything that runs long enough to switch away from it. Each report replaces the
terminal's root record; `working`/`blocked` vanish at the next prompt, `done`/`error` stay.

## Ideas not implemented yet (researched 2026-12-15)

1. **Rex for iOS** (iOS 26+, pair with `client.pair_device`): answer blocked agents from the phone.
2. **`rex forward`** for dev servers on remote hosts instead of ad-hoc `ssh -L`.
