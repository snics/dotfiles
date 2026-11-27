{
  config,
  host,
  inputs,
  lib,
  ...
}:
let
  homebrewTaps = lib.escapeShellArg "${
    config.nix-homebrew.prefixes.${config.nix-homebrew.defaultArm64Prefix}.library
  }/Taps";
in
{
  # An official Homebrew keeps its taps in Library/Taps, git-ignored, so autoMigrate leaves them
  # behind; with immutable taps nix-homebrew then stops with "Taps is in the way" — after it has
  # already removed bin/brew, which aborts the whole activation. Move a real Taps directory aside
  # first (once: afterwards Taps is a link into the store). The declared taps replace it.
  system.activationScripts.setup-homebrew.text = lib.mkBefore ''
    if [[ -d ${homebrewTaps} && ! -L ${homebrewTaps} ]]; then
      homebrew_taps_backup=${homebrewTaps}.pre-nix-$(/bin/date +%Y%m%d%H%M%S)
      echo "moving the existing Homebrew taps aside to $homebrew_taps_backup" >&2
      /bin/mv ${homebrewTaps} "$homebrew_taps_backup"
    fi
  '';

  nix-homebrew = {
    enable = true;
    inherit (host) user;
    autoMigrate = true;
    mutableTaps = false;
    taps = {
      "homebrew/homebrew-core" = inputs.homebrew-core;
      "homebrew/homebrew-cask" = inputs.homebrew-cask;
      "bramstein/homebrew-webfonttools" = inputs.homebrew-webfonttools;
      "j0urneyk/homebrew-tap" = inputs.homebrew-herdrctx;
      "robusta-dev/homebrew-holmesgpt" = inputs.homebrew-holmesgpt;
    };

    # Keep Homebrew after the Nix profiles in the login PATH.
    enableBashIntegration = false;
    enableFishIntegration = false;
    enableZshIntegration = false;
  };

  # Homebrew after the Nix profiles (order 1000), before /usr/local/bin and Apple's directories
  # (1200), in every login shell. A /etc/paths.d entry would be a symlink, which path_helper skips.
  environment.systemPath = lib.mkOrder 1100 [
    "${config.homebrew.prefix}/bin"
    "${config.homebrew.prefix}/sbin"
  ];

  homebrew = {
    enable = true;
    inherit (host) user;
    taps = builtins.attrNames config.nix-homebrew.taps;
    global.brewfile = true;

    onActivation = {
      # Preserve the existing kegs during the first switch.
      cleanup = "none";
      autoUpdate = false;
      upgrade = false;
    };

    # Fully qualified names use nix-darwin's per-formula tap trust.
    brews = [
      "j0urneyk/tap/herdrctx"
      "pkgx"
      "trash"
    ];

    # The shared Nix list provides Claude Code and Codex. Fonts are managed
    # through fonts.packages.
    casks = [
      "1password"
      "1password-cli"
      "balenaetcher"
      "bartender"
      "basictex"
      "battle-net"
      "bitwarden"
      "cardhop"
      "cleanshot"
      "discord"
      "docker-desktop"
      "elgato-stream-deck"
      "elgato-wave-link"
      "figcraft"
      "figma"
      "flutter"
      "ghostty"
      "gitbutler"
      "gitkraken"
      "google-chrome"
      "gcloud-cli"
      "gpg-suite"
      "imageoptim"
      "kaleidoscope"
      "keepingyouawake"
      "keka"
      "kekaexternalhelper"
      "keymapp"
      "lens"
      "linear"
      "linearmouse"
      "macfuse"
      "microsoft-teams"
      "mission-control-plus"
      "morgen"
      "obs"
      "obsidian"
      "onekey"
      "parallels"
      "pdfcraft"
      "photocraft"
      "podman-desktop"
      "proxyman"
      "qmk-toolbox"
      "rapidapi"
      "raycast"
      "reader"
      "scansnap-home"
      "screen-studio"
      "slack"
      "spotify"
      "stats"
      "superhuman"
      "t3-code@nightly"
      # The GUI variant: only it can use an exit node (decisions log "Remote access").
      "tailscale-app"
      "the-unarchiver"
      "thebrowsercompany-dia"
      "todoist-app"
      "tor-browser"
      "transmit"
      "tyme"
      "vagrant"
      "vlc"
      "vscodium"
      "yubico-authenticator"
      "zed"
      "zoom"
      "qlmarkdown"
      "quicklook-video"
      "syntax-highlight"
    ];

    # Requires the signed-in App Store account that owns these apps.
    masApps = {
      Compressor = 424390742;
      "Final Cut Pro" = 424389933;
      "HP Smart" = 1474276998;
      "Logic Pro" = 634148309;
      Loxone = 1159613409;
      Xcode = 497799835;
    };
  };
}
