# Nix itself. The official installer only bootstraps; nix-darwin owns the daemon and nix.conf.
_: {
  nix = {
    enable = true;
    channel.enable = false; # flakes only
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "root"
        "@admin"
      ];
      warn-dirty = false;
    };
    gc = {
      automatic = true;
      interval = [
        {
          Weekday = 0;
          Hour = 3;
          Minute = 15;
        }
      ];
      options = "--delete-older-than 30d";
    };
    optimise = {
      automatic = true;
      interval = [
        {
          Weekday = 0;
          Hour = 4;
          Minute = 15;
        }
      ];
    };
  };
}
