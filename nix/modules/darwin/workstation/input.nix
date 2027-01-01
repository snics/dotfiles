_: {
  system.defaults = {
    NSGlobalDomain = {
      # Home Manager also sets tap-to-click in the ByHost global domain.
      "com.apple.mouse.tapBehavior" = 1;
      "com.apple.swipescrolldirection" = false;

      AppleKeyboardUIMode = 2; # Keyboard navigation on macOS Sonoma and later.
      ApplePressAndHoldEnabled = false;
      KeyRepeat = 1;
      InitialKeyRepeat = 10;

      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;

      AppleMeasurementUnits = "Centimeters";
      # AppleMetricUnits: a boolean in CustomUserPreferences (ui.nix) — nix-darwin's typed option
      # writes an integer over pikachu's boolean.
    };

    # nix-darwin writes these to both the built-in and Bluetooth trackpad domains.
    # Tap to click stays unmanaged: undecided, and off on the built-in trackpad today.
    trackpad = {
      TrackpadRightClick = true;
      # Reserve three fingers for dragging and move the competing swipes to four.
      TrackpadThreeFingerDrag = true;
      TrackpadThreeFingerHorizSwipeGesture = 0;
      TrackpadThreeFingerVertSwipeGesture = 0;
      TrackpadFourFingerHorizSwipeGesture = 2;
      TrackpadFourFingerVertSwipeGesture = 2;
    };
  };
}
