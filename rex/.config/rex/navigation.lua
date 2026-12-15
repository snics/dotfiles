-- Seamless Ctrl+h/j/k/l between Rex panes and NeoVim splits (what
-- herdr-splits.nvim did under herdr).
--
-- Rex side (here): when the focused pane runs nvim, the key is passed through
-- and NeoVim decides. Anywhere else Rex moves focus itself.
-- NeoVim side (nvim/lua/plugins/smart-splits.lua): smart-splits moves between
-- NeoVim windows and, at the edge of NeoVim's layout, runs `rex focus <dir>`.
--
-- Trade-off kept from herdr: in a plain shell these keys no longer reach the
-- shell (Ctrl+L clear-screen, Ctrl+K kill-line). Use `clear` instead.

local util = require("util")

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind("ctrl+" .. key, function(ctx)
    if util.foreground_is_vim(ctx) then
      return false -- send the key to NeoVim
    end
    rex.session.focus_direction{ session_id = ctx.session_id, direction = direction }
    return true
  end)
end

-- Alt+Shift+h/j/k/l resizes Rex panes (left Option is Alt, see settings.lua).
-- Plain Alt+j/k stays free for NeoVim's move-line mappings.
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind("alt+shift+" .. key, "pane.resize", { direction = direction, amount = 5 })
end
