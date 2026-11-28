# Base role — every host. Add modules by adding files to modules/darwin/base/ or modules/home/base/.
{ dotlib, host, ... }:
{
  imports = dotlib.importDir ../modules/darwin/base;
  home-manager.users.${host.user}.imports = [
    ../modules/home/options.nix
  ]
  ++ dotlib.importDir ../modules/home/base;
}
