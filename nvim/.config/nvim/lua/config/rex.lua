-- Rex integration (no-op outside a Rex pane).
--
-- 1. Session resume: after :mksession, report `nvim -S <file>` to Rex over
--    OSC 7577 so a restored Rex session reopens NeoVim with that session.
--    Rex only trusts session files under ~/.local/state/nvim/sessions
--    (rex/.config/rex/resume.lua). Recipe from
--    https://www.superlogical.com/rex/docs/customize/resume-rules#example-neovim-sessions
-- 2. <leader>\ starts Claude Code in a Rex split beside NeoVim (what herd.nvim's
--    agent float did under herdr).

local token = vim.env.OSC7577_TOKEN
-- Child processes (terminals, :!) must not inherit the token.
vim.env.OSC7577_TOKEN = nil

if token then
  vim.api.nvim_create_autocmd("SessionWritePost", {
    group = vim.api.nvim_create_augroup("rex_resume", { clear = true }),
    callback = function()
      local argv = { "nvim", "-S", vim.v.this_session }
      for i, arg in ipairs(argv) do
        argv[i] = vim.base64.encode(arg)
      end
      -- This process is NeoVim's server; the terminal runs its parent, the TUI.
      local body = ("pid=%d:time=%d:argv=%s"):format(vim.uv.os_getppid(), os.time(), table.concat(argv, ","))
      local mac = vim.fn.sha256(body .. ":" .. token)
      io.stderr:write("\27]7577;", body, ":mac=", mac, "\27\\")
    end,
  })
end

if vim.env.REX_BLOCK then
  vim.keymap.set("n", "<leader>\\", function()
    vim.system({ "rex", "run", "--split", "right", "--ratio", "40", "--cwd", vim.fn.getcwd(), "--", "claude" })
  end, { desc = "Claude Code in a Rex split" })
end
