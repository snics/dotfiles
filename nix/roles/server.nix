# Server role — headless 24/7 Macs (Mac minis). Add modules by adding files to
# modules/darwin/server/ or modules/home/server/; never list them here.
# Must evaluate on the stable channel: no nix-darwin/HM master-only options.
{ dotlib, host, ... }:
{
  imports = dotlib.importDir ../modules/darwin/server;
  home-manager.users.${host.user}.imports = dotlib.importDir ../modules/home/server;
}
