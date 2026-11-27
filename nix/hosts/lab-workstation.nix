{ lib, ... }:
{
  # Exercise the pinned Homebrew setup with one small app. No App Store login: App Store apps
  # are per host (nix/hosts/pikachu.nix), the role declares none.
  homebrew = {
    brews = lib.mkForce [ ];
    casks = lib.mkForce [ "keepingyouawake" ];
  };
}
