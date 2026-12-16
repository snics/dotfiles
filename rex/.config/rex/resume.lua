-- Resume rules: which programs Rex brings back after a server restart or
-- reboot (session restore). Claude Code and Codex resume by default; these
-- rules only narrow that down.
-- Docs: https://www.superlogical.com/rex/docs/customize/resume-rules

-- Only resume agents inside the project trees and this repo — never an agent
-- that was started in $HOME or /tmp.
local trusted_dirs = { "~/Projects", "~/.dotfiles" }
rex.set("resume.trust.claude.dir", trusted_dirs)
rex.set("resume.trust.codex.dir", trusted_dirs)

-- A Claude Code started with --dangerously-skip-permissions comes back with
-- permission checks turned on again instead of silently keeping the bypass.
rex.set("resume.trust.claude.flags.--dangerously-skip-permissions", "drop")

-- NeoVim reports `nvim -S <session>` itself (nvim/lua/config/rex.lua)
-- after :mksession; only session files from NeoVim's state dir are trusted.
rex.set("resume.trust.nvim", {
  command = { "nvim", "-S", rex.match.under("~/.local/state/nvim/sessions") },
})
