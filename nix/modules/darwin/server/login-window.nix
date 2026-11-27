{ host, ... }:
{
  system.defaults.loginwindow = {
    GuestEnabled = false;
    DisableConsoleAccess = true;
    LoginwindowText =
      if host.loginwindowText == null then
        "${host.name} · managed by ~/.dotfiles (nix-darwin)"
      else
        host.loginwindowText;
  };
}
