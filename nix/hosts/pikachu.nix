{ hostname, username, ... }: {
  networking.hostName     = hostname;
  networking.computerName = "Pikachu";
  system.primaryUser      = username;
  system.stateVersion     = 7;

  nixpkgs.hostPlatform = "aarch64-darwin";

  # Determinate Systems owns /etc/nix/nix.conf — nix-darwin MUST NOT also manage Nix.
  nix.enable = false;

  users.users.${username} = {
    name = username;
    home = "/Users/${username}";
  };
}
