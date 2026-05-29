{ hostname, username, ... }: {
  networking.hostName = hostname;
  system.primaryUser  = username;
  system.stateVersion = 7;

  nixpkgs.hostPlatform = "aarch64-darwin";
  nix.enable = false;

  users.users.${username} = {
    name = username;
    home = "/Users/${username}";
  };
}
