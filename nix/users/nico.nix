{ inputs, hostname, username, ... }: {
  imports = [
    ../modules/home/symlinks.nix
    ../modules/home/migration/cli-tier.nix
    ../modules/home/migration/editors-tier.nix
    ../modules/home/migration/shell-tier.nix
  ];

  home.username      = username;
  home.homeDirectory = "/Users/${username}";
  home.stateVersion  = "25.11";

  programs.home-manager.enable = true;
}
