{
  host,
  pkgs,
  pkgsUnstable,
  lib,
  ...
}:
lib.mkIf (host.role == "workstation") {
  home-manager.users.${host.user}.home.packages = import ../packages/workstation-containers.nix {
    inherit pkgs pkgsUnstable lib;
  };
}
