{ config, ... }:
let
  home = config.users.users.${config.system.primaryUser}.home;
in
{
  system.defaults = {
    finder = {
      NewWindowTarget = "Other";
      NewWindowTargetPath = "file://${home}/Projects/";
      FXRemoveOldTrashItems = true;
      ShowHardDrivesOnDesktop = true;
      ShowExternalHardDrivesOnDesktop = true;
      ShowRemovableMediaOnDesktop = true;
      ShowMountedServersOnDesktop = true;

      AppleShowAllFiles = true;
      ShowStatusBar = true;
      ShowPathbar = true;
      _FXShowPosixPathInTitle = true;
      _FXSortFoldersFirst = true;
      _FXSortFoldersFirstOnDesktop = true;
      FXPreferredViewStyle = "Nlsv"; # List view for folders without a saved view.
      FXDefaultSearchScope = "SCcf"; # Search the current folder.
      FXEnableExtensionChangeWarning = false;
      QuitMenuItem = true;
    };

    NSGlobalDomain = {
      AppleShowAllExtensions = true;
      "com.apple.springing.enabled" = true;
      "com.apple.springing.delay" = 0.0; # Live value.
    };

    desktopservices = {
      DSDontWriteNetworkStores = true;
      DSDontWriteUSBStores = true;
    };

    CustomUserPreferences = {
      NSGlobalDomain.NSToolbarTitleViewRolloverDelay = 0.0;
      "com.apple.finder" = {
        DisableAllAnimations = true;
        OpenWindowForNewRemovableDisk = true;
        WarnOnEmptyTrash = false;

        FXInfoPanesExpanded = {
          General = true;
          OpenWith = true;
          Privileges = true;
          MetaData = true;
        };

        # Manage the desktop's icon view without replacing saved Finder window views.
        DesktopViewSettings.IconViewSettings = {
          arrangeBy = "grid";
          gridSpacing = 100.0;
          iconSize = 80.0;
          textSize = 12.0;
          labelOnBottom = false;
          showItemInfo = true;
          showIconPreview = true;
          backgroundType = 0;
          # Live values; leaving them out would rewrite the dictionary on every switch.
          backgroundColorRed = 1.0;
          backgroundColorGreen = 1.0;
          backgroundColorBlue = 1.0;
          gridOffsetX = 0.0;
          gridOffsetY = 0.0;
          viewOptionsVersion = 1;
        };
      };
      "com.apple.frameworks.diskimages" = {
        auto-open-ro-root = true;
        auto-open-rw-root = true;
      };
    };
  };
}
