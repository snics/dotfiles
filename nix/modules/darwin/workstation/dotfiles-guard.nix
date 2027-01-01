# The dotfile-link guard (nix/modules/home/base/dotfiles-guard.sh) as the very first activation
# step: a switch that would meet GNU Stow links on Home Manager's paths — or drop the links of a
# cut-over home (manageLinks = false: a stale checkout, darwin-rebuild --rollback) — stops before
# nix-homebrew, Homebrew, /etc, launchd or Home Manager change anything. Home Manager runs the
# same check again first in its own activation. Workstations only: servers start with Home
# Manager's links and never had Stow.
{ config, lib, ... }:
let
  user = config.system.primaryUser;
  inherit (config.users.users.${user}) home;
in
{
  system.activationScripts.preActivation.text = lib.mkBefore ''
    ${config.home-manager.users.${user}.my.dotfiles.guard} ${lib.escapeShellArg home}
  '';
}
