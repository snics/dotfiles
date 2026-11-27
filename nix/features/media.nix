{
  host,
  pkgs,
  pkgsUnstable,
  lib,
  ...
}:
lib.mkIf (host.role == "workstation") {
  home-manager.users.${host.user}.home.packages = import ../packages/workstation-media.nix {
    inherit pkgs pkgsUnstable lib;
  };

  homebrew.brews = [
    "bramstein/webfonttools/sfnt2woff"
    "pdfcraft-cli"
    "photocraft-cli"
  ];
}
