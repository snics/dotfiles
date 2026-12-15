-- Custom actions: the herdr plugins and popups, rebuilt on Rex's Lua API.
-- Every action shows up in the command palette (Cmd+Shift+P) under its
-- category, so nothing here depends on remembering a key. keys.lua binds them.
--
--   herdr (plugin / popup)            Rex action here (key: keys.lua, Cmd+B …)
--   ─────────────────────────────     ─────────────────────────────
--   lazygit / tuicr popups            popup_lazygit (g) / popup_tuicr (r)
--   yazi / btop / k9s / scratch       popup_yazi (f) / popup_btop (s) / popup_k9s (k) / popup_scratch (t)
--   herdrctx (sessions)               built-in session.switch (Cmd+K)
--   sessionizer                       project_open (o)
--   herdr-worktrunk open / merge      worktree_open (w) / worktree_new (n) / worktree_merge (m)
--   herdr-hunk-diff review            hunk_review (h)
--   herdr-plus "Spawn Agent"          agent_split (.)
--   nvim / zed launchers              split_nvim (e) / open_zed (E)

local util = require("util")

local function popup_action(name, title, cmdline, size)
  rex.action{
    name = name,
    title = title,
    category = "Popups",
    run = function(ctx)
      return util.popup(ctx, cmdline, size)
    end,
  }
end

-- Popups close when their program exits — `q` in lazygit/yazi/tuicr/btop,
-- Ctrl+C in k9s and on the scratch shell's empty prompt (zsh/conf.d/50-keybindings.zsh
-- arms that through REX_POPUP=1).
popup_action("popup_lazygit", "Popup: lazygit", "lazygit", 0.9)
popup_action("popup_yazi", "Popup: yazi file manager", "yazi", 0.85)
popup_action("popup_btop", "Popup: btop system monitor", "btop", 0.85)
popup_action("popup_k9s", "Popup: k9s", "k9s", 0.9)
popup_action("popup_scratch", "Popup: scratch shell", "env REX_POPUP=1 zsh -l", 0.7)
popup_action("popup_tuicr", "Popup: tuicr branch review", "tuicr-branch", 0.9)

-- ── Projects (replaces herdr-sessionizer) ───────────────────────────────
-- One Rex session per project, labelled with the repo name: picking a project
-- that already has a session switches to it. A new session asks for the agent
-- (Codex or Claude Code) and opens two tabs in the repo:
--   agent  the agent (60%) beside a live `hunk diff` (40%) — hunk reloads while
--          the agent writes (watch = true in hunk/.config/hunk/config.toml), so
--          its changes are reviewable as they happen
--   shell  a plain shell
-- Rex has no diff viewer of its own; hunk is the review surface.

local PROJECT_ROOTS = {
  "~/Projects/Clients",
  "~/Projects/GitHub",
  "~/Projects/Startups",
  "~/Projects/Talks",
  "~/Projects/Workshop",
  "~/.dotfiles",
}

local function list_projects()
  local roots = table.concat(PROJECT_ROOTS, " ")
  -- A repo is a directory holding a .git directory (worktrees hold a .git
  -- file and live under ~/Projects/_worktrees, which is not a root).
  local r = rex.exec(util.zsh(
    "fd --hidden --no-ignore --type d --max-depth 5 --glob .git " .. roots .. " 2>/dev/null"
  ), { timeout = 15 })
  local items, seen = {}, {}
  if not r or not r.ok then
    return items
  end
  for line in r.stdout:gmatch("[^\n]+") do
    local repo = line:gsub("/%.git/?$", "")
    if not seen[repo] then
      seen[repo] = true
      local name = repo:match("([^/]+)$")
      local parent = repo:sub(1, #repo - #name - 1):gsub("^" .. (os.getenv("HOME") or "~"), "~")
      items[#items + 1] = { id = repo, title = name, subtitle = parent, icon = "folder" }
    end
  end
  table.sort(items, function(a, b) return a.title:lower() < b.title:lower() end)
  return items
end

local function session_by_label(label)
  local res = rex.call("session.list")
  for _, s in ipairs((res and res.sessions) or {}) do
    if s.label == label then
      return s.session_id or s.id
    end
  end
  return nil
end

local AGENTS = {
  { id = "codex", title = "Codex", icon = "terminal" },
  { id = "claude", title = "Claude Code", icon = "terminal" },
}

local function open_project(repo)
  local label = repo:match("([^/]+)$")
  local existing = session_by_label(label)
  if existing then
    rex.client.queue("session.select", { session_id = existing })
    return existing
  end
  local agent = rex.ui.pick{ title = "Agent for " .. label, items = AGENTS, confirm = "Start" }
  if not agent then
    return nil
  end
  local shell = function(command)
    local options = { cwd = repo }
    if command then
      options.command = util.zsh(command)
      options.shell = "none"
    end
    return rex.layout.block{ flavor = util.SHELL, options = options }
  end
  local res, err = rex.call("session.create", {
    label = label,
    initial_windows = {
      {
        window_label = "agent",
        layout = rex.layout.horizontal(0.6, shell(agent), shell("hunk diff")),
      },
      { window_label = "shell", layout = shell(nil) },
    },
  })
  if not res then
    error("session.create failed: " .. tostring(err))
  end
  -- session.create activates the last window; bring the agent tab to the front.
  local agent_window = res.initial_windows and res.initial_windows[1] and res.initial_windows[1].window_id
  rex.client.queue("session.select", { session_id = res.session_id, window_id = agent_window })
  return res.session_id
end

rex.action{
  name = "project_open",
  title = "Open Project…",
  category = "Projects",
  keywords = "sessionizer repo workspace",
  run = function(ctx)
    local items = list_projects()
    if #items == 0 then
      error("no git repositories found under the project roots")
    end
    local repo = rex.ui.pick{ title = "Open project", items = items, confirm = "Open" }
    if repo then
      return open_project(repo)
    end
  end,
}

-- ── Worktrees (replaces herdr-worktrunk) ────────────────────────────────
-- Worktrunk stays the single owner of worktree paths and hooks; Rex only opens
-- the result as a new tab of the current session, labelled with the branch.

local OPEN_IN_TAB = "-x rex -- window new --cwd '{{ worktree_path }}' '{{ branch | sanitize }}'"

rex.action{
  name = "worktree_open",
  title = "Worktree: Switch / Open…",
  category = "Worktrees",
  keywords = "wt worktrunk branch",
  run = function(ctx)
    return util.popup(ctx, "wt switch --branches --remotes --no-cd " .. OPEN_IN_TAB, 0.8)
  end,
}

rex.action{
  name = "worktree_new",
  title = "Worktree: New Branch…",
  category = "Worktrees",
  keywords = "wt worktrunk create branch",
  run = function(ctx)
    local branch = rex.ui.input{ title = "New branch (worktree)", placeholder = "feat/…" }
    if not branch or branch == "" then
      return nil
    end
    if not branch:match("^[%w%._/%-]+$") then
      error("invalid branch name: " .. branch)
    end
    return util.popup(ctx, "wt switch --create '" .. branch .. "' --no-cd " .. OPEN_IN_TAB, 0.8)
  end,
}

rex.action{
  name = "worktree_merge",
  title = "Worktree: Merge into Default Branch",
  category = "Worktrees",
  keywords = "wt worktrunk merge squash",
  run = function(ctx)
    -- Keep the popup up after wt exits so its result can be read.
    return util.popup(ctx, "zsh -c 'wt merge; print; read -sk \"?Press any key to close\"'", 0.8)
  end,
}

-- ── Review ──────────────────────────────────────────────────────────────

rex.action{
  name = "hunk_review",
  title = "Review: hunk diff of this worktree",
  category = "Review",
  keywords = "diff review hunk",
  run = function(ctx)
    return util.split(ctx, "hunk diff", "horizontal", 0.45)
  end,
}

-- ── Agents & editors ────────────────────────────────────────────────────

rex.action{
  name = "agent_split",
  title = "Agent: Start beside this pane…",
  category = "Agents",
  keywords = "claude codex spawn agent",
  run = function(ctx)
    local agent = rex.ui.pick{
      title = "Start agent",
      items = {
        { id = "claude", title = "Claude Code", icon = "terminal" },
        { id = "codex", title = "Codex", icon = "terminal" },
      },
    }
    if agent then
      return util.split(ctx, agent, "horizontal", 0.5)
    end
  end,
}

rex.action{
  name = "split_nvim",
  title = "Editor: NeoVim beside this pane",
  category = "Editors",
  run = function(ctx)
    return util.split(ctx, "nvim", "horizontal", 0.5)
  end,
}

rex.action{
  name = "open_zed",
  title = "Editor: Open this directory in Zed",
  category = "Editors",
  run = function(ctx)
    local r = rex.exec(util.zsh("zed ."), { cwd = util.cwd(ctx), timeout = 10 })
    return r and r.ok
  end,
}
