# pikachu — the daily-driver MacBook (registry entry in hosts.toml, loaded by lib/mkDarwin.nix).
{ host, ... }:
{
  # Stow → Home Manager cutover (_docs/workstation-cutover.md). While this is false GNU Stow
  # owns the dotfile links and Home Manager leaves them alone. `just stow-to-hm` unstows the
  # packages and sets it to true, `just hm-to-stow` sets it back — change it only with those.
  home-manager.users.${host.user}.my.dotfiles.manageLinks = false;

  # App Store apps need the signed-in Apple ID that owns them (activation runs `mas install`), so
  # they are this host's, not the workstation role's.
  homebrew.masApps = {
    Compressor = 424390742;
    "Final Cut Pro" = 424389933;
    "HP Smart" = 1474276998;
    "Logic Pro" = 634148309;
    Loxone = 1159613409;
    Xcode = 497799835;
  };
}
