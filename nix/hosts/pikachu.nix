# pikachu — the daily-driver MacBook (registry entry in hosts.toml, loaded by lib/mkDarwin.nix).
{ host, ... }:
{
  # Stow → Home Manager cutover (_docs/workstation-cutover.md). While this is false GNU Stow
  # owns the dotfile links and Home Manager leaves them alone. `just stow-to-hm` unstows the
  # packages and sets it to true, `just hm-to-stow` sets it back — change it only with those.
  home-manager.users.${host.user}.my.dotfiles.manageLinks = false;
}
