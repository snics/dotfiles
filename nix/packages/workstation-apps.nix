{
  pkgs,
  pkgsUnstable,
  lib,
}:

# GUI apps that nixpkgs packages well; nix-darwin copies them to /Applications/Nix Apps. Everything
# else with a window stays a Homebrew cask (modules/darwin/workstation/homebrew.nix).
with pkgs;
[
  freelens-bin
  keepingyouawake
  podman-desktop
]
