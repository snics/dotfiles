-- Rex — terminal + multiplexer for agent work (replaced herdr, 2026-12).
-- Docs: https://www.superlogical.com/rex/docs/
--
-- Read by the Rex SERVER. After editing:  rex config check && rex config reload
-- (or Ctrl+B Shift+R). Rex does not watch this file.
--
-- Layout of this directory (linked whole by Stow / Home Manager):
--   init.lua        this file — loads the modules below
--   util.lua        helpers (cwd of the focused pane, popups, splits)
--   actions.lua     custom actions: popups, project picker, worktrees, review
--   keys.lua        key bindings (Ctrl+B prefix)
--   navigation.lua  Ctrl+h/j/k/l across Rex panes and NeoVim splits
--   resume.lua      session-restore trust rules
--   hosts.lua       other Rex servers (the Mac mini, once it runs Rex.app)
--   scripts/        `rex do` scripts, not loaded here (apply-settings.lua)
--
-- App settings (theme, font, Option key) are client settings, not part of
-- this file: scripts/apply-settings.lua sets them (`just rex-settings`).

require("actions")
require("keys")
require("navigation")
require("resume")
require("hosts")
