-- Other Rex servers this Mac connects to. Rex.app lists them in the sidebar and
-- `Cmd+B Shift+M` (session.new.on_host) opens a session on one of them.
--
-- The Mac mini hosts persistent agent sessions once it runs the Nix branch
-- (feature `rex`: Rex.app in its auto-login session, nix/features/rex.nix).
-- Rex reaches it over SSH on the tailnet as the admin user; the SSH key it
-- uses is set in Rex.app → Settings → Remote Hosts (the 1Password agent, or a
-- key whose public half is in nix/keys/ssh/admin/).
--
-- Prepared but off until the mini is set up — an unreachable host only shows
-- as offline. Flip MINI_READY when `ssh admin@mini-m5pro-24g-01 rex version`
-- works from this Mac.
local MINI_READY = false

if MINI_READY then
  rex.host{
    label = "mini",
    endpoints = { "ssh://admin@mini-m5pro-24g-01" },
    icon = "server",
  }
end
