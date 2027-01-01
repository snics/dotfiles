# The admin account nix-darwin and Home Manager act on.
{ host, ... }:
{
  system.primaryUser = host.user;
  system.stateVersion = 7;
  users.users.${host.user} = {
    name = host.user;
    home = "/Users/${host.user}";
  };
}
