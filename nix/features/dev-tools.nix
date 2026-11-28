{
  host,
  pkgs,
  pkgsUnstable,
  lib,
  ...
}:
lib.mkIf (host.role == "workstation") {
  # Keg-only toolchain and libraries; see the note in packages/workstation-sdks.nix.
  homebrew.brews = [
    "freetds"
    "gmp"
    "krb5"
    "swift"
  ];

  home-manager.users.${host.user}.home.packages = import ../packages/workstation-sdks.nix {
    inherit pkgs pkgsUnstable lib;
  };
}
