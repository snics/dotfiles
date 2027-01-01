# GUI apps from nixpkgs: nix-darwin copies them to /Applications/Nix Apps, where Spotlight finds them.
# Updating a copied app needs the App Management (or Full Disk Access) permission for the terminal
# that runs the switch.
{
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
{
  environment.systemPackages = import ../../../packages/workstation-apps.nix {
    inherit lib pkgs pkgsUnstable;
  };
}
