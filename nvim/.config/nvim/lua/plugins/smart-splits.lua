-- Ctrl+h/j/k/l across NeoVim splits and Rex panes; Alt+Shift+h/j/k/l resizes
-- NeoVim splits. Replaced herdr-splits.nvim (2026-12, herdr → Rex).
--
-- smart-splits has no Rex backend, so none is configured: it moves between
-- NeoVim windows, and at the edge of NeoVim's layout `move.at_edge` hands the
-- move to Rex with `rex focus <dir>`. The Rex half lives in
-- rex/.config/rex/navigation.lua — it passes Ctrl+h/j/k/l through to the pane
-- when nvim is in the foreground, and moves Rex focus everywhere else.
-- Outside Rex (SSH, containers) REX_BLOCK is unset and the edge stops.
--
-- Alt+Shift+h/j/k/l is bound by Rex itself (Rex pane resize), so inside Rex
-- these resize mappings only fire in other terminals; <C-arrows> resize
-- NeoVim windows everywhere (config/keymaps.lua).
local function rex_at_edge(ctx)
  if vim.env.REX_BLOCK and vim.fn.executable("rex") == 1 then
    vim.system({ "rex", "focus", ctx.direction })
  end
end

return {
  "smart-splits-nvim/smart-splits.nvim",
  version = "^3.0.0",
  opts = {
    move = { at_edge = rex_at_edge },
  },
  keys = {
    { "<C-h>", function() require("smart-splits").move_cursor_left() end,  desc = "Go to left pane (Rex-aware)" },
    { "<C-j>", function() require("smart-splits").move_cursor_down() end,  desc = "Go to lower pane (Rex-aware)" },
    { "<C-k>", function() require("smart-splits").move_cursor_up() end,    desc = "Go to upper pane (Rex-aware)" },
    { "<C-l>", function() require("smart-splits").move_cursor_right() end, desc = "Go to right pane (Rex-aware)" },
    { "<M-H>", function() require("smart-splits").resize_left() end,  desc = "Resize window left" },
    { "<M-J>", function() require("smart-splits").resize_down() end,  desc = "Resize window down" },
    { "<M-K>", function() require("smart-splits").resize_up() end,    desc = "Resize window up" },
    { "<M-L>", function() require("smart-splits").resize_right() end, desc = "Resize window right" },
  },
}
