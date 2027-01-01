# nh (decisions log "Switch UX"): `nh darwin switch` builds with a readable diff of what changes,
# then switches. Workstations only: programs.nh exists on nix-darwin master, and servers switch
# through fleet-apply. No `nh clean` — nix.gc already runs from launchd (nix/modules/darwin/base).
{ config, ... }:
{
  programs.nh = {
    enable = true;
    flake = "${config.my.dotfiles.path}/nix";
  };
}
