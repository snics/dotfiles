# Keybindings Cheatsheet

Unified keyboard shortcut reference across all tools in this dotfiles setup.

**Design principle:** `hjkl` for direction, `|/-` for splits, `z` for zoom — consistent across all layers.

**Modifier strategy:**

| Layer | Modifier | Why |
|-------|----------|-----|
| AeroSpace (window manager) | `Hyper+` (`Ctrl+Option+Shift+Cmd`, Caps Lock via Raycast) | No app binds all four modifiers; AeroSpace's `Alt` defaults would collide with NeoVim, Rex resize and the zsh launchers |
| Rex (terminal + multiplexer) | `Cmd+` defaults, `Cmd+B` launcher prefix | Cmd never reaches the terminal, so nothing is taken from NeoVim, the shell or tmux |
| Rex navigation | `Ctrl+hjkl` (no prefix) | Seamless with NeoVim via smart-splits.nvim |
| NeoVim (editor) | `Space` leader | Standard in LazyVim/AstroNvim |
| macOS / Raycast | `Super+` (Cmd) | Kept free, no conflicts |

---

## AeroSpace

Tiling window manager on Nix workstations (`services.aerospace`,
`nix/modules/darwin/workstation/aerospace.nix`). Every main-mode binding uses **Hyper** = `Ctrl+Option+Shift+Cmd`:
Caps Lock through Raycast's Hyper Key, and a tap on its own is `Escape`. Setup and Secure Input
caveats: `_docs/raycast-hyper-key.md`. `Hyper+.` stays unbound (macOS sysdiagnose).

### Windows & Workspaces

| Shortcut | Action |
|----------|--------|
| `Hyper+h/j/k/l` | Focus window left/down/up/right |
| `Hyper+Arrow` | Move window left/down/up/right |
| `Hyper+1..9` | Switch to workspace 1–9 |
| `Hyper+Tab` | Back to the previous workspace |
| `Hyper+m` | Move mode (below) |
| `Hyper+;` | Service mode (below) |

### Layout

| Shortcut | Action |
|----------|--------|
| `Hyper+\` | Tile side by side (`h_tiles`) — like the `\` split elsewhere |
| `Hyper+-` | Tile stacked (`v_tiles`) — like the `-` split elsewhere |
| `Hyper+a` | Toggle accordion ↔ tiles (keeps the orientation) |
| `Hyper+[` / `]` | Shrink / grow the window (`resize smart ∓50`) |
| `Hyper+=` | Balance window sizes |
| `Hyper+z` | Zoom: AeroSpace fullscreen toggle (not native macOS fullscreen) |

### Move mode (`Hyper+m`)

| Key | Action |
|-----|--------|
| `1..9` | Send the window to workspace 1–9, back to main mode |
| `Shift+1..9` | Send the window and follow it, back to main mode |
| `h/j/k/l` | Move the window (stays in move mode) |
| `Tab` | Send the workspace to the next monitor, back to main mode |
| `Esc` / `Enter` | Back to main mode (a Caps Lock tap is `Esc`) |

### Service mode (`Hyper+;`)

| Key | Action |
|-----|--------|
| `Esc` | Reload the config, back to main mode |
| `r` | Reset the layout (flatten the workspace tree) |
| `f` | Toggle floating / tiling |
| `Backspace` | Close all other windows on the focused workspace |
| `h/j/k/l` | Join with the neighbour left/down/up/right (nested container) |

While a mode is active, its plain keys are captured system-wide — leave it with `Esc`. Hyper
bindings pause while macOS Secure Input is on (password fields, Secure Keyboard Entry).

---

## Rex

Terminal + multiplexer in one app (replaced Ghostty + herdr, 2026-12),
configured in Lua under `rex/.config/rex/` — `keys.lua` and `navigation.lua`
are the source of truth for this section. Rex's own `Cmd` shortcuts do the
multiplexer work; the custom actions sit behind one launcher prefix,
**`Cmd+B`** (Cmd never reaches the terminal, so `Ctrl+B` belongs to NeoVim,
the shell and tmux again). `Esc` cancels a started sequence; Rex lists what can
follow as soon as `Cmd+B` is pressed. Every custom action is also in the command palette
(`Cmd+Shift+P`).

### Navigation (no prefix)

| Shortcut | Action |
|----------|--------|
| `Ctrl+h/j/k/l` | Navigate panes. When the focused pane runs NeoVim the key passes through and smart-splits.nvim moves between NeoVim windows, handing over to Rex (`rex focus`) at the edge of NeoVim's layout. Trade-off: in a plain shell these keys no longer reach the shell (`Ctrl+L` clear-screen, `Ctrl+K` kill-line) — use `clear` |
| `Alt+Shift+h/j/k/l` | Resize the Rex pane — **left** Option is Alt (`left_sends_alt`, set by `just rex-settings`); right Option stays compose for ö/ä/ü, `{[]}` etc. Plain `Alt+j/k` stays free for NeoVim move-line. |

### Rex defaults (tabs, panes, sessions)

| Shortcut | Action |
|----------|--------|
| `Cmd+T` / `Cmd+1..9` | New tab / go to tab |
| `Cmd+D` / `Cmd+Shift+D` | Split right / down |
| `Cmd+Shift+Enter` | Zoom pane |
| `Cmd+W` / `Cmd+Shift+T` | Close pane / reopen the last closed one |
| `Cmd+[` / `Cmd+]` | Previous / next pane |
| `Alt+Cmd+Arrow` | Focus pane in a direction |
| `Alt+Cmd+[` | Navigate back (previous pane, any tab or session) |
| `Cmd+K` / `Cmd+N` | Change session / new session |
| `Cmd+P` | Go to anything (sessions, tabs, panes, processes) |
| `Cmd+Shift+P` | Command palette |
| `Cmd+Shift+C` | Copy mode (vi keys, `y` yank) |
| `Cmd+F` / `Cmd+G` | Find / find next |
| `Cmd+.` | Activity — agents by status, blocked first |
| `Cmd+/` | Sidebar |
| `Cmd+Y` | Quick Look the files and links on screen |

Full list: `rex keymap` and https://www.superlogical.com/rex/docs/reference/mac-actions.

### Launcher (`Cmd+B`, then)

| Key | Action | Mnemonic |
|-----|--------|----------|
| `g` | lazygit popup (90%) | **G**it |
| `r` | tuicr branch review popup (`tuicr-branch`, 90%) | **R**eview |
| `f` | yazi popup (85%) | **F**iles |
| `s` | btop popup (85%) | **S**ystem |
| `k` | k9s popup (90%) | **K**ubernetes |
| `t` | Scratch shell popup (70%) | **T**erminal |
| `o` | Project picker — one session per repo under `~/Projects/{Clients,GitHub,Startups,Talks,Workshop}` and `~/.dotfiles`; a new one asks Codex/Claude Code and opens tab `agent` (agent 60% + live `hunk diff` 40%) and tab `shell` | **O**pen |
| `w` | Worktree picker (`wt switch --branches --remotes`, popup) → opens the worktree as a new tab | **W**orktree |
| `n` | New worktree branch (prompt) → new tab | **N**ew |
| `m` | `wt merge` the current worktree (popup stays until a key) | **M**erge |
| `h` | `hunk diff` in a split (live; comments go back via hunk's agent skill) | **H**unk |
| `Shift+m` | New session on another host (the Mac mini, once `rex/.config/rex/hosts.lua` enables it) | **M**ini |
| `e` / `Shift+e` | NeoVim split / open the directory in Zed | **E**dit |
| `.` | Start an agent beside this pane (picker: Codex / Claude Code) | — |
| `=` / `Space` | Balance splits / float the pane | — |
| `Shift+r` | Reload the Rex config | **R**eload |

Popups close when their program exits: `q` in lazygit/yazi/btop/tuicr,
`Ctrl+c` in k9s, `Ctrl+c` or `Esc` on the scratch shell's empty prompt
(`REX_POPUP=1`, `zsh/conf.d/50-keybindings.zsh`).

---

## NeoVim

Leader: **`Space`**

### Window Navigation

| Shortcut | Action |
|----------|--------|
| `Ctrl+h/j/k/l` | Navigate windows — Rex-aware via smart-splits.nvim (crosses into Rex panes at the edge) |
| `Ctrl+Arrow` | Resize window (2px) |
| `Alt+Shift+h/j/k/l` | Inside Rex: Rex pane resize (Rex binds the chord); outside Rex: resize window (smart-splits) |
| `Space \` | Claude Code in a Rex split to the right (only inside Rex) |

### File & Buffer

| Shortcut | Action |
|----------|--------|
| `Space w` | Save |
| `Space W` | Save and close |
| `Space e` | File explorer (Snacks) |
| `Space ff` | Find files |
| `Space fg` | Git files |
| `Space fr` | Recent files |
| `Space fs` | Grep string |
| `Space fw` | Grep word under cursor |
| `Space fb` | Buffers |
| `]b` / `[b` | Next / previous buffer |
| `Space bd` | Delete buffer |

### Code (LSP)

| Shortcut | Action |
|----------|--------|
| `gd` | Go to definition |
| `gD` | Go to declaration |
| `gr` | Find references |
| `gI` | Go to implementation |
| `gy` | Go to type definition |
| `grt` | Go to type definition (NeoVim 0.12 native) |
| `grx` | Run CodeLens action (NeoVim 0.12 native) |
| `K` | Hover documentation |
| `Space ca` | Code actions |
| `Space cr` | Rename symbol |
| `Space cd` | Line diagnostics |
| `Space cf` | Format |

### Git

| Shortcut | Action |
|----------|--------|
| `Space gg` | Lazygit |
| `Space gb` | Branches |
| `Space gl` | Log |
| `Space gs` | Status |
| `Space ghs` | Stage hunk |
| `Space ghr` | Reset hunk |
| `Space ghp` | Preview hunk |
| `Space ghb` | Blame line |
| `Space gvv` | Open Diffview |

### Search

| Shortcut | Action |
|----------|--------|
| `Space sg` | Grep |
| `Space sw` | Grep word/selection |
| `Space sr` | Search & Replace (grug-far) |
| `Space sh` | Help pages |
| `Space sk` | Keymaps |
| `Space ss` | LSP Symbols |

### Debug (DAP)

| Shortcut | Action |
|----------|--------|
| `Space db` | Toggle breakpoint |
| `Space dc` | Continue |
| `Space du` | Toggle UI |
| `F5` | Start/Continue |
| `F10` / `F11` / `F12` | Step Over / Into / Out |

### Test (Neotest)

| Shortcut | Action |
|----------|--------|
| `Space tt` | Run nearest test |
| `Space tf` | Run file tests |
| `Space ta` | Run all tests |
| `Space ts` | Toggle summary |

### AI

| Shortcut | Action |
|----------|--------|
| `Space aC` | Claude Code bridge status (claudecode.nvim; claude runs in a Rex pane, connects via `/ide`) |
| `Space as` | Send selection to Claude Code (visual) |
| `Space ay` / `an` | Accept / deny Claude Code diff |
| `Space ax` | Chat with Codex (ACP via codex-acp, ChatGPT auth, via codecompanion) |
| `Space aw` | Toggle Windsurf Virtual Text |
| `Space aa` | Toggle chat (CodeCompanion) |
| `Space ap` | Action palette |
| `Space ai` | Inline edit |

### Movement

| Shortcut | Action |
|----------|--------|
| `s` / `S` | Flash jump / treesitter (visual `S` = add surround) |
| `Alt+j` / `Alt+k` | Move line(s) down / up |
| `jj` / `jk` | Exit insert mode |
| `Ctrl+u` / `Ctrl+d` | Half-page up / down (smooth) |

### UI Toggles

| Shortcut | Action |
|----------|--------|
| `Space uh` | Toggle inlay hints (enabled by default) |
| `Space uH` | Toggle colorizer |
| `Space ua` | Toggle animations |

### Folds (ufo.nvim)

| Shortcut | Action |
|----------|--------|
| `zR` / `zM` | Open / close all folds |
| `zr` / `zm` | Open / close one level |
| `zK` | Peek fold preview |

### Treesitter Selection (visual mode, NeoVim 0.12 native)

> `an` is now the native treesitter node textobject. The "around number" textobject has been remapped to `aN`.

| Shortcut | Action |
|----------|--------|
| `van` | Expand treesitter selection (around node) |
| `vin` | Shrink treesitter selection (inner node) |
| `v]n` | Select next sibling node |
| `v[n` | Select previous sibling node |
| `Ctrl+Enter` | Expand treesitter selection (alias for `van`) |
| `Ctrl+Backspace` | Shrink treesitter selection (alias for `vin`) |
| `vaN` | Around number (textobject, remapped from `an`) |

### Session / Quit

| Shortcut | Action |
|----------|--------|
| `Space qr` | Restart NeoVim (`:restart`, NeoVim 0.12) |

### Undo

| Shortcut | Action |
|----------|--------|
| `Space sU` | Undo tree (`:Undotree`, NeoVim 0.12 native) |

---

## Zed

Leader: **`Space`** (Vim mode)

### AI / Agents (Space a)

| Shortcut | Action |
|----------|--------|
| `Space a a` | Toggle agent focus |
| `Space a m` | Model selector |
| `Space a M` | Cycle favorite models |
| `Space a p` | Profile selector |
| `Space a P` | Manage profiles |
| `Space a t` | Cycle mode selector |
| `Space a i` | Inline assist |
| `Space a c` | New Claude Code thread |
| `Space a g` | New Gemini CLI thread |
| `Space a x` | New Codex thread |

### Agent Panel

| Shortcut | Action |
|----------|--------|
| `Ctrl+Shift+z` | Zoom panel |
| `Ctrl+Shift+h` | Increase dock size |
| `Ctrl+Shift+l` | Decrease dock size |
| `Ctrl+Shift+=` | Reset dock size |

### Navigation

| Shortcut | Action |
|----------|--------|
| `Space Space` | File finder (with preview, v1.9) |
| `Space ,` | Tab switcher |
| `Space /` | Live grep — Text Finder (with preview, v1.9) |
| `Space :` | Command palette |
| `Ctrl+h/j/k/l` | Navigate panes |
| `Cmd+Alt+p` | Toggle picker preview (in file/text finder) |
| `Cmd+Alt+→/↓/↑` | Move preview right / below / hide |

### Code

| Shortcut | Action |
|----------|--------|
| `Space ca` | Code actions |
| `Space cr` | Rename |
| `Space cd` | Hover |
| `Space cf` | Format |
| `Space cg` | Git blame |

### Git (Space g)

| Shortcut | Action |
|----------|--------|
| `Space gs` | Git panel |
| `Space gb` | Git branch |
| `Space gd` | Toggle diff hunks |
| `Space ghs` | Stage hunk |
| `Space ghr` | Restore hunk |
| `Space ghp` | Preview hunk |

---

## Shell (Zsh)

### FZF & Atuin

| Shortcut | Action |
|----------|--------|
| `Ctrl+T` | File finder (bat/eza preview) |
| `Ctrl+R` | History search (Atuin) |
| `Alt+C` | Directory changer (eza preview) |
| `Ctrl+/` | Toggle preview (inside fzf) |
| `Up` / `Down` | Prefix search (Atuin) |
| `Ctrl+1..9` | Quick shortcuts (Atuin) |

### TUI Launchers (same letters as the Rex popups; yazi only via `Cmd+B f`, Alt+F is forward-word)

| Shortcut | Tool | Mnemonik |
|----------|------|----------|
| `Alt+G` | lazygit | **G**it |
| `Alt+S` | btop | **S**ystem monitor |
| `Alt+K` | k9s | **K**ubernetes |

### Aliases

| Alias | Command |
|-------|---------|
| `vim` / `vi` | nvim |
| `z` / `zi` | zoxide (smart cd) |
| `..` / `...` / `....` | Navigate up 1/2/3 dirs |
| `cl` | clear |
| `dcup` / `dcdown` | docker compose up/down |
| `dclogs` / `dcps` | docker compose logs/ps |

---

## K9s

### Custom Plugin Shortcuts

| Shortcut | Action |
|----------|--------|
| `b` | kubectl-blame |
| `Shift+D` | Debug container |
| `d` | Dive (image inspect) |
| `Shift+E` | Watch events |
| `Ctrl+L` | Raw logs follow |
| `Shift+L` | Logs in less |
| `Shift+T` | Stern multi-pod logs |
| `v` | Helm values |
| `Shift+K` | KRR recommendations |
| `Shift+H` | HolmesGPT troubleshoot |

### Flux (GitOps) Plugin Shortcuts

Scoped to Flux resources ([derailed/k9s flux.yaml](https://github.com/derailed/k9s/blob/master/plugins/flux.yaml)).

| Shortcut | Scope | Action |
|----------|-------|--------|
| `Shift+T` | HelmRelease, Kustomization, ResourceSet, InputProvider, FluxInstance | Toggle suspend/resume |
| `Shift+R` | GitRepository, HelmRelease, Kustomization, ImageRepository, ImageUpdateAutomation, ResourceSet, InputProvider, FluxInstance | Flux reconcile |
| `Shift+Z` | HelmRepository, OCIRepository | Flux reconcile source |
| `Shift+S` | HelmRelease, Kustomization | List suspended resources |
| `Shift+F` | all | Flux trace (remapped from upstream `Shift+Q` to avoid clash with HolmesGPT) |

---

## Worktrunk

Git worktree manager (`wt`) for parallel agent workflows. Worktrees live
centrally in `~/Projects/_worktrees/<repo-dir>/<branch>` (`<repo-dir>` = the
repo's on-disk directory name; `~/.dotfiles` maps to `dotfiles` via a
per-project override so the tree is not hidden); config stowed from
`worktrunk/.config/worktrunk/config.toml`, per-repo hooks in `.config/wt.toml`.

### CLI essentials

| Command | Action |
|---------|--------|
| `wt switch <branch>` | Switch to a worktree (creates dir on demand, cds there) |
| `wt switch -c <branch>` | Create branch + worktree, run hooks |
| `wt switch -c <branch> -x claude` | Create worktree and launch Claude Code in it |
| `wt switch mr:<N>` | Check out a GitLab MR's branch as a worktree |
| `wt switch` | Interactive picker (see below) |
| `wt list` | Worktree table for the CURRENT repo: status, diff, CI, agent markers 🤖/💬 |
| `wt issue <N>` | GitLab issue → `<N>-<slug>` branch + worktree + agent (see the wt-issue skill) |
| `wt issue <N> --no-mr` | Same, but this branch gets no draft MR on publish |
| `wt publish` | Push the branch; opens the draft MR in MR mode (`--no-mr` to skip, `--dry-run`) |
| `wt publish --refs` | Force `Refs #<N>` instead of `Closes` (auto for non-main targets like `develop`) |
| `wt merge` | Squash → rebase → hooks → fast-forward into default branch → cleanup |
| `wt remove` | Remove worktree + branch (recognizes GitLab squash merges) |
| `wt step commit` | Stage + commit with Claude-Haiku-generated message |

### Picker (inside `wt switch`)

| Shortcut | Action |
|----------|--------|
| `↑`/`↓`, type | Navigate / filter |
| `Enter` | Switch to selection |
| `Alt+c` | Create branch from typed text |
| `Alt+x` | Remove selected worktree |
| `Alt+o` | Open PR/MR URL |
| `Alt+p` / `Alt+1`–`8` | Toggle preview / preview tabs (diff, log, remote, MR, …) |

---

## T3 Code

GUI for Claude Code and Codex threads (`t3-code@nightly`). These are T3's
defaults; `~/.t3/userdata/keybindings.json` is deliberately not tracked (see
`t3/AGENTS.md`). `Cmd` = `mod`.

### Threads & Composer

| Shortcut | Action |
|----------|--------|
| `Cmd+n` / `Cmd+Shift+o` | New thread |
| `Cmd+Shift+n` | New thread in the current project |
| `Cmd+Shift+m` | Model picker — choose the account (Claude Privat / Work, Codex) |
| `Cmd+Shift+↑` / `Cmd+Shift+↓` | Previous / next provider (in model picker) |
| `Cmd+Shift+a` | Composer mode (default / plan) |
| `Cmd+Shift+e` | Reasoning effort |
| `Cmd+Enter` | Send in background (new draft) / send alternate (turn running) |
| `Cmd+Shift+Enter` | Steer with the queued message |
| `Cmd+Shift+[` / `Cmd+Shift+]` | Previous / next thread |
| `Cmd+1`–`9` | Jump to thread 1–9 |
| `Cmd+u` | Usage page (per-account limits: `l`, tokens: `t`, cost: `c`) |

### Panels

| Shortcut | Action |
|----------|--------|
| `Cmd+k` | Command palette |
| `Cmd+p` | File picker |
| `Cmd+Shift+f` | Project search |
| `Cmd+b` | Toggle sidebar |
| `Cmd+Shift+b` | Toggle thread panel |
| `Cmd+d` | Toggle diff |
| `Cmd+j` | Toggle terminal (inside: `Cmd+d` split, `Cmd+n` new, `Cmd+w` close) |
| `Cmd+Shift+j` | Toggle preview |

---

## Hunk

Review-first diff viewer (`hunk diff` / `hunk show`, `git hd` / `git hs`).
Defaults plus three custom bindings; remappable via `[keybindings]` in
`hunk/.config/hunk/config.toml`. Mouse works everywhere in parallel.

### Navigation

| Shortcut | Action |
|----------|--------|
| `j` / `k` | Scroll one row |
| `d` / `u` | Half page down/up |
| `g` / `G` | Jump to start / end |
| `[` / `]` | Previous / next hunk |
| `{` / `}` | Previous / next annotated hunk |
| `(` / `)` | Previous / next annotated file (custom) |
| `,` / `.` | Previous / next file |
| `Z` | Center current line, vim `zz` (custom) |
| `/` | Focus file filter |
| `Tab` | Switch focus files ↔ filter |

### View

| Shortcut | Action |
|----------|--------|
| `0` / `1` / `2` | Auto / split / stack layout |
| `s` | Toggle files pane |
| `a` | Toggle agent notes |
| `l` / `w` / `m` / `M` | Line numbers / wrap / hunk headers / menu bar |
| `t` | Theme selector |
| `z` | Expand/collapse selected context |

### Actions

| Shortcut | Action |
|----------|--------|
| `c` | Add review note |
| `e` | Open selected file in `$EDITOR` (nvim jumps to line) |
| `r` | Refresh review |
| `?` / `q` | Help / quit |

---

## Cross-Tool Consistency

These bindings use the same key across all layers. Letters map to **function**,
not tool name (`f` = files, `g` = git, `s` = system, `k` = kubernetes).

| Key | Shell (Zsh) | Rex | NeoVim | Zed | AeroSpace |
|-----|-------------|-------|--------|-----|-----------|
| `hjkl` | — | `Ctrl+hjkl` navigate | `Ctrl+hjkl` navigate | `Ctrl+hjkl` navigate | `Hyper+hjkl` focus window |
| `\|` / `-` | — | `Cmd+D` / `Cmd+Shift+D` split | — | — | `Hyper+\` / `-` side by side / stacked |
| `z` | — | `Cmd+Shift+Enter` zoom | `Space z` zen | `Space z` zen | `Hyper+z` fullscreen |
| `f` | — | `Cmd+B f` yazi | `Space ff` find files | `Space Space` file finder | — |
| `g` | `Alt+G` lazygit | `Cmd+B g` lazygit popup | `Space gg` lazygit | `Space gs` git panel | — |
| `s` | `Alt+S` btop | `Cmd+B s` btop | — | — | — |
| `k` | `Alt+K` k9s | `Cmd+B k` k9s | — | — | — |
