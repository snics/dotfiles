-- Key bindings: Rex's own Cmd defaults for everything Rex already does, and
-- one launcher prefix, Cmd+B, for the custom actions in actions.lua.
--
-- Why Cmd+B and not Ctrl+B (decided 2026-12-15): Cmd chords never reach the
-- terminal, so the prefix steals nothing from NeoVim, the shell (Ctrl+B =
-- back one char) or a tmux on a server (whose own prefix is Ctrl+B). Cmd+B is
-- one of the few Cmd letters neither Rex nor macOS uses.
--
-- Rex defaults this setup relies on (not rebound here; full list: `rex keymap`,
-- https://www.superlogical.com/rex/docs/reference/mac-actions):
--   Cmd+T new tab          Cmd+1..9 go to tab        Cmd+W close pane
--   Cmd+D split right      Cmd+Shift+D split down     Cmd+Shift+Enter zoom
--   Cmd+[ / Cmd+] prev/next pane   Alt+Cmd+arrows focus   Alt+Cmd+[ navigate back
--   Cmd+K change session   Cmd+N new session          Cmd+P go to anything
--   Cmd+Shift+P palette    Cmd+Shift+C copy mode      Cmd+F find
--   Cmd+. activity (agents by status)                 Cmd+/ sidebar
--   Cmd+Y Quick Look       Cmd+Shift+T reopen closed pane
--
-- _docs/keybindings.md mirrors this file — update both together.

local P = "cmd+b>"

local function launcher(key, action, args)
  rex.bind(P .. key, action, args)
end

-- Popups (letter = tool, as with the old tmux/herdr launchers)
launcher("g", "popup_lazygit")
launcher("r", "popup_tuicr")
launcher("f", "popup_yazi")
launcher("s", "popup_btop")
launcher("k", "popup_k9s")
launcher("t", "popup_scratch")

-- Projects, worktrees, review
launcher("o", "project_open")
launcher("w", "worktree_open")
launcher("n", "worktree_new")
launcher("m", "worktree_merge")
launcher("h", "hunk_review")
launcher("shift+m", "session.new.on_host") -- new session on another host (the Mac mini)

-- Editors and agents
launcher("e", "split_nvim")
launcher("shift+e", "open_zed")
launcher(".", "agent_split")

-- Panes the Rex defaults leave without a key
launcher("=", "pane.balance")
launcher("space", "pane.float")

-- Config and help
launcher("shift+r", "client.config.reload")
-- No key for the hint list: with "Show Key Sequence Hints" on (apply-settings.lua)
-- Rex lists the possible next keys as soon as Cmd+B is pressed. (client.key_hints.show
-- is documented but Rex.app 1.0.0 does not have it — it warned on load.)
