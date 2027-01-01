# Workstation role — daily-driver Macs (unstable channel). Add modules by adding files to
# modules/darwin/workstation/ or modules/home/workstation/.
# Minimal until the workstation migration (Spec 2/3); the decisions are already in
# _planning/nix-research/findings-2026-11-27.md.
{ dotlib, host, ... }:
{
  imports = dotlib.importDir ../modules/darwin/workstation;
  home-manager.users.${host.user}.imports = dotlib.importDir ../modules/home/workstation;
}
