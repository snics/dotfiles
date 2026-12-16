-- Apply the Rex.app settings this setup expects — the GUI half that init.lua
-- cannot set (theme, font, Option key, notifications). Idempotent: every value
-- is set explicitly, never toggled.
--
-- Run:   just rex-settings          (_install/rex.sh --settings)
--   or:  rex do ~/.config/rex/scripts/apply-settings.lua
--
-- Needs Rex.app running with Settings → General → Remote Control on; without
-- it the app refuses every action and this script reports that.
-- Setting names: https://www.superlogical.com/rex/docs/reference/mac-actions

local settings = {
  -- Look: our Catppuccin Mocha (themes/catppuccin-mocha-dotfiles: Mantle
  -- background, brighter ANSI 8) + Lilex, as nvim, lazygit, k9s, hunk, tuicr.
  { "client.setting.interface.appearance.scheme", { value = "dark" } },

  { "client.setting.terminal.typography.font", { value = "Lilex Nerd Font" } },
  { "client.setting.terminal.typography.size", { value = 16 } },
  -- +20 % line height: the two-line prompt and dense TUIs felt cramped at 0 (2026-12-16).
  { "client.setting.terminal.typography.line_height", { value = 20 } },
  { "client.setting.terminal.cursor.style", { value = "underline" } },

  -- Left Option is Alt (Alt+Shift+hjkl resize, nvim Alt+j/k move-line); right
  -- Option still composes ö/ä/ü and { [ ] } | @ \ ~.
  { "client.setting.terminal.keyboard.option", { value = "left_sends_alt" } },

  -- Show the keys that can follow Cmd+B.
  { "client.setting.terminal.keyboard.sequence_hints", { value = true } },

  -- Agent attention: system notifications + Dock badge for agents that wait
  -- or fail in a background tab (herdr's toast + chime equivalent).
  { "client.setting.notifications.activity.system_notifications", { value = true } },
  { "client.setting.notifications.activity.dock_badge", { value = true } },
  { "client.setting.notifications.activity.sounds", { value = true } },

  -- Cmd+P (Go to Anything) only works with this experiment on in Rex.app 1.0.0:
  -- without it the action reports "isn't available here right now".
  { "client.setting.developer.experimental.new_quick_switcher", { value = true } },

  -- Panes: highlight the focused one, keep splits balanced as panes come and go.
  { "client.setting.interface.active_panes.active_border", { value = true } },
  { "client.setting.interface.splits_focus.autobalance", { value = true } },
}

-- The Mac client to configure: client=<full client:… id>, else the first
-- connected Rex.app (kind "app", platform macos).
local client = rex.args.client
if not client then
  local list = rex.call("client.list") or {}
  for _, c in ipairs(list.clients or {}) do
    if c.info and c.info.kind == "app" and c.info.platform == "macos" and c.connection_state == "connected" then
      client = c.client_id
      break
    end
  end
end
if not client then
  rex.log("error", "no Rex.app client connected — open Rex.app first")
  rex.stop(2)
end

local failed = {}

-- Theme: select it if an earlier run imported it, import it otherwise (an import
-- always adds a new custom theme, so re-importing would pile up copies).
local theme = "catppuccin-mocha-dotfiles"
local chosen = rex.call("client.perform", { client_id = client, action = "client.theme.change", args = { name = theme } })
if not chosen then
  local path = (os.getenv("HOME") or "") .. "/.config/rex/themes/" .. theme
  local res, err = rex.call("client.perform", { client_id = client, action = "client.theme.import", args = { path = path } })
  if not res then
    failed[#failed + 1] = "client.theme.import: " .. tostring(err)
  end
end

for _, s in ipairs(settings) do
  local action, args = s[1], s[2]
  local res, err = rex.call("client.perform", { client_id = client, action = action, args = args })
  if not res then
    failed[#failed + 1] = action .. ": " .. tostring(err)
  end
end

if #failed > 0 then
  for _, f in ipairs(failed) do
    rex.log("warn", f)
  end
  rex.stop(1)
end
return { applied = #settings }
