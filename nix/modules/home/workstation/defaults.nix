{ lib, ... }:
{
  targets.darwin.currentHostDefaults = {
    NSGlobalDomain = {
      "com.apple.mouse.tapBehavior" = 1; # Live value.
      # System Settings mirrors the trackpad gestures here; keep the mirror in step with the
      # trackpad domains (three-finger drag on, swipes moved to four fingers).
      "com.apple.trackpad.threeFingerDragGesture" = true; # boolean (System Settings ignores an integer)
      "com.apple.trackpad.threeFingerHorizSwipeGesture" = 0;
      "com.apple.trackpad.threeFingerVertSwipeGesture" = 0;
      "com.apple.trackpad.fourFingerHorizSwipeGesture" = 2;
      "com.apple.trackpad.fourFingerVertSwipeGesture" = 2;
    };
    "com.apple.ImageCapture".disableHotPlug = true;
    # Control Center uses this preference on Macs with a battery.
    "com.apple.controlcenter".BatteryShowPercentage = true;
  };

  home.activation.workstationFolders = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run /bin/mkdir -p "$HOME/Projects"
    run /bin/mkdir -p "$HOME/Documents/Screenshots" ||
      echo "WARNING: Could not create the Screenshots directory in Documents." >&2
    run /usr/bin/chflags nohidden "$HOME/Library" ||
      echo "WARNING: Could not clear the hidden flag on ~/Library." >&2
    run /usr/bin/xattr -d com.apple.FinderInfo "$HOME/Library" 2>/dev/null || true
  '';
}
