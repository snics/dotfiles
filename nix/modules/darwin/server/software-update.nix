_: {
  system.defaults = {
    CustomSystemPreferences."/Library/Preferences/com.apple.SoftwareUpdate" = {
      AutomaticCheckEnabled = true;
      AutomaticDownload = true;
      CriticalUpdateInstall = true;
      ConfigDataInstall = true;
    };

    SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;
  };
}
