{
  host,
  pkgs,
  pkgsUnstable,
  lib,
  ...
}:
lib.mkIf (host.role == "workstation") {
  home-manager.users.${host.user}.home.packages = import ../packages/workstation-k8s.nix {
    inherit pkgs pkgsUnstable lib;
  };
}
