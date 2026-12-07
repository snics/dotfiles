# Dock — fully declarative (decisions log "Dock (workstation)"): layout, behaviour, hot corners.
# Changes go through the repo; manual drags are reset on the next switch.
#
# The layout mirrors _macOS/dock-apps.sh (DOCK_APPS / DOCK_FOLDERS) and the behaviour
# _macOS/dock.sh, which Homebrew-only Macs keep running (`mkdock`); a workstation stops using it
# with its first switch (_docs/workstation-cutover.md, "The Dock"). Keep both in sync until the
# legacy path is retired — _test/dock-sync-test.sh fails when the lists diverge.
#
# Not here: Mission Control's expose-group-apps (aerospace.nix sets it on for AeroSpace;
# dock.sh had it off) and dock.sh's Launchpad reset (Tahoe replaced Launchpad).
{
  config,
  lib,
  ...
}:
let
  user = config.system.primaryUser;
  inherit (config.users.users.${user}) home;

  spacer = {
    spacer.small = false;
  };

  # dock-apps.sh `path|view|display|sort` = nix-darwin `path`, `showas`, `displayas`, `arrangement`
  # (its sort names are spelled `date-added`, … instead of `dateadded`, …).
  folder = path: showas: displayas: arrangement: {
    folder = {
      inherit
        path
        showas
        displayas
        arrangement
        ;
    };
  };
  folders = [
    (folder "${home}/Projects" "list" "folder" "name")
    (folder "${home}/Downloads" "list" "folder" "date-added")
    (folder "/Applications" "grid" "folder" "name")
  ];

  # Folder tiles of missing directories show as "?"; dock.sh created them, so do we (as the user).
  homeFolders = lib.filter (lib.hasPrefix "${home}/") (map (f: f.folder.path) folders);
in
{
  system.defaults.dock = {
    # Apps that are not installed yet show as "?" until they are (pure evaluation cannot skip them
    # like dock.sh did). Every app here must come from a cask, the App Store or macOS itself.
    persistent-apps = [
      "/System/Applications/System Settings.app"
      "/Applications/Elgato Wave Link.app"
      "/Applications/Spotify.app"
      spacer
      "/Applications/Google Chrome.app"
      "/Applications/Dia.app"
      spacer
      "/Applications/Superhuman.app"
      "/Applications/Morgen.app"
      "/Applications/Slack.app"
      spacer
      "/Applications/Obsidian.app"
      "/Applications/Reader.app"
      "/Applications/Ghostty.app"
      "/Applications/T3 Code (Nightly).app"
      "/Applications/Zed.app"
      "/Applications/GitKraken.app"
      spacer
    ];
    persistent-others = folders;

    # Behaviour (dock.sh).
    mouse-over-hilite-stack = true;
    tilesize = 49;
    mineffect = "scale";
    minimize-to-application = true;
    enable-spring-load-actions-on-all-items = true;
    show-process-indicators = true;
    launchanim = false;
    expose-animation-duration = 0.1;
    mru-spaces = false;
    # The Dock stays visible (live value); the timings only matter if auto-hide is toggled on.
    autohide = false;
    autohide-delay = 0.0;
    autohide-time-modifier = 0.0;
    showhidden = true;
    show-recents = false;

    # Hot corners. nix-darwin rejects dock.sh's 0 (no-op); 1 means "disabled".
    wvous-tl-corner = 1;
    wvous-tr-corner = 12; # Notification Center
    wvous-bl-corner = 4; # Desktop
    wvous-br-corner = 2; # Mission Control
  };

  # dock.sh keys without a typed nix-darwin option.
  system.defaults.CustomUserPreferences."com.apple.dock" = {
    no-bouncing = true;
    # Hot corners fire without a modifier key.
    wvous-tl-modifier = 0;
    wvous-tr-modifier = 0;
    wvous-bl-modifier = 0;
    wvous-br-modifier = 0;
  };

  # nix-darwin writes the Dock (and restarts it) before Homebrew installs the casks the tiles point
  # to, so a fresh Mac shows "?" tiles. Restart the Dock once more at the very end, after Homebrew
  # and Home Manager, so the new apps and folders resolve. No Dock (switch over SSH without a GUI
  # login) is fine.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    for dir in ${lib.escapeShellArgs homeFolders}; do
      if [ ! -d "$dir" ]; then
        sudo --user=${lib.escapeShellArg user} -- mkdir -p -- "$dir" ||
          printf >&2 'warning: could not create Dock folder %s\n' "$dir"
      fi
    done
    echo >&2 "restarting Dock..."
    killall -qu ${lib.escapeShellArg user} Dock || true
  '';
}
