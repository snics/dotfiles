-- Shared helpers for the Rex config (required by keys.lua, popups.lua, ...).
--
-- Everything here runs inside an action or key handler, never at load time:
-- Rex API calls need a client, and load time has none.

local M = {}

M.TERMINAL = "com.superlogical.terminal"
M.SHELL = "com.superlogical.terminal.shell"

-- Programs that handle Ctrl+h/j/k/l themselves and hand off to Rex at their
-- edge (nvim via smart-splits.nvim, see nvim/lua/plugins/smart-splits.lua).
local VIM = { nvim = true, vim = true, vi = true }

-- The focused terminal's foreground process, or nil (no block, not a terminal).
function M.foreground(ctx)
  if not ctx or not ctx.block_id then
    return nil
  end
  local ok, res = pcall(rex.block.call, M.TERMINAL, "process", { block_id = ctx.block_id })
  if not ok or type(res) ~= "table" then
    return nil
  end
  return res.foreground
end

function M.foreground_is_vim(ctx)
  local fg = M.foreground(ctx)
  return fg ~= nil and VIM[fg.name or ""] == true
end

-- Working directory of the focused pane: what the shell last reported (OSC 7),
-- else the foreground process's cwd, else $HOME. Popups and splits open here,
-- so lazygit, tuicr and wt act on the worktree the agent is in.
function M.cwd(ctx)
  if ctx and ctx.block_id then
    local ok, res = pcall(rex.block.call, M.TERMINAL, "pwd", { block_id = ctx.block_id })
    if ok and type(res) == "table" and type(res.pwd) == "string" and res.pwd ~= "" then
      return res.pwd
    end
  end
  local fg = M.foreground(ctx)
  if fg and fg.cwd then
    return fg.cwd
  end
  return os.getenv("HOME")
end

-- Rex runs a command with the login shell's environment, but Homebrew, krew and
-- the Nix profile are only put on PATH by ~/.zshrc. Run tools through an
-- interactive login zsh so they resolve exactly as in a normal pane.
function M.zsh(cmdline)
  return { "/bin/zsh", "-lic", "exec " .. cmdline }
end

-- A floating layer centred over the active window that closes with its
-- program — the herdr/tmux "display-popup" equivalent.
function M.popup(ctx, cmdline, size)
  size = size or 0.85
  local off = (1 - size) / 2
  return rex.session.new_layer{
    session_id = ctx.session_id,
    bounds = { off, off, size, size },
    focus = true,
    layout = rex.layout.block{
      flavor = M.SHELL,
      options = { command = M.zsh(cmdline), shell = "none", cwd = M.cwd(ctx) },
    },
  }
end

-- A split beside the focused pane, running cmdline (or a shell when nil).
function M.split(ctx, cmdline, direction, ratio)
  local options = { cwd = M.cwd(ctx) }
  if cmdline then
    options.command = M.zsh(cmdline)
    options.shell = "none"
  end
  return rex.session.new_split{
    session_id = ctx.session_id,
    anchor_id = ctx.block_id,
    direction = direction or "horizontal",
    side = "after",
    ratio = ratio or 0.5,
    focus = true,
    layout = rex.layout.block{ flavor = M.SHELL, options = options },
  }
end

return M
