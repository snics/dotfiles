{ config, ... }:
let
  home = config.users.users.${config.system.primaryUser}.home;
in
{
  system.defaults = {
    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      # Wallpaper tinting uses the macOS default. Accessibility writes run in activation.nix.
      AppleShowScrollBars = "Always";
      NSUseAnimatedFocusRing = false;
      NSWindowResizeTime = 0.001;
      NSWindowShouldDragOnGesture = true;
      NSNavPanelExpandedStateForSaveMode = true;
      NSNavPanelExpandedStateForSaveMode2 = true;
      PMPrintingExpandedStateForPrint = true;
      PMPrintingExpandedStateForPrint2 = true;
      NSDocumentSaveNewDocumentsToCloud = false;
      NSDisableAutomaticTermination = true;
    };

    WindowManager = {
      GloballyEnabled = false;
      # EnableStandardClickToShowDesktop: an integer in CustomUserPreferences below, the type
      # macOS writes (the typed option would write a boolean).
      EnableTiledWindowMargins = false;
      StandardHideWidgets = true;
    };

    menuExtraClock = {
      ShowDayOfWeek = true;
      ShowDate = 0; # Show the date when space allows (the live value).
      ShowAMPM = true;
    };

    screencapture = {
      location = "${home}/Documents/Screenshots";
      disable-shadow = true;
      show-thumbnail = false;
    };

    ActivityMonitor = {
      OpenMainWindow = false; # Live value; never decided otherwise.
      IconType = 5;
      ShowCategory = 100; # All processes.
      SortColumn = "CPUUsage";
      SortDirection = 0;
    };

    CustomUserPreferences = {
      # Keep the types macOS itself writes (pikachu's live values).
      NSGlobalDomain.AppleMetricUnits = true;
      # 0 limits clicking the wallpaper to show the desktop to Stage Manager.
      "com.apple.WindowManager".EnableStandardClickToShowDesktop = 0;
      "com.apple.print.PrintingPrefs"."Quit When Finished" = true;
      # Siri is disabled independently of Apple Intelligence.
      "com.apple.Siri" = {
        StatusMenuVisible = false;
        VoiceTriggerUserEnabled = false;
      };
      "com.apple.assistant.support"."Assistant Enabled" = false;
      "com.apple.Terminal" = {
        SecureKeyboardEntry = true;
        ShowLineMarks = 0;
      };
      "com.google.Chrome" = {
        AppleEnableSwipeNavigateWithScrolls = false;
        AppleEnableMouseSwipeNavigateWithScrolls = false;
      };
    };
  };
}
