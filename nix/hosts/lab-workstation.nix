{ lib, ... }:
{
  # Exercise the pinned Homebrew setup with one small app and no App Store login.
  homebrew = {
    brews = lib.mkForce [ ];
    casks = lib.mkForce [ "keepingyouawake" ];
    masApps = lib.mkForce { };
  };
}
