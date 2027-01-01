# pikachu — the daily-driver MacBook (registry entry in hosts.toml, loaded by lib/mkDarwin.nix).
{ host, ... }:
{
  # Stow → Home Manager cutover (_docs/workstation-cutover.md). While this is false GNU Stow
  # owns the dotfile links and Home Manager leaves them alone. `just stow-to-hm` unstows the
  # packages and sets it to true, `just hm-to-stow` sets it back — change it only with those.
  home-manager.users.${host.user}.my.dotfiles.manageLinks = false;

  # First switch only (_docs/workstation-cutover.md, "First switch"): the declared casks that are
  # not installed on pikachu yet. Their installers (tailscale-app runs a privileged pkg) must not
  # be able to stop the first activation after Homebrew's migration. Empty this list and switch
  # again once the first switch went through.
  my.homebrew.deferredCasks = [
    "tailscale-app"
    # Installed outside Homebrew: bundle would adopt them.
    "chatgpt"
    "insta360-link-controller"
    "navigator"
    "openaudible"
    "pdf-expert"
    "pen"
    "thebrowsercompany-dia"
    "wifiman"
    "wispr-flow"
  ];

  # App Store apps need the signed-in Apple ID that owns them (activation runs `mas install`), so
  # they are this host's, not the workstation role's.
  homebrew.masApps = {
    "Final Cut Pro" = 424389933;
    "HP Smart" = 1474276998;
    Loxone = 1159613409;
    Xcode = 497799835;
  };
}
