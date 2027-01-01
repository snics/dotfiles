# Home Manager basics for every host's admin user.
{ host, ... }:
{
  home = {
    username = host.user;
    homeDirectory = "/Users/${host.user}";
    # First release applied to real hardware; never change it afterwards.
    stateVersion = "26.05";
  };
  programs.home-manager.enable = true;
}
