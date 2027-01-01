{
  config,
  host,
  lib,
  ...
}:
let
  inherit (config.power) sleep;
  pmsetMinutes = value: if value == "never" then "0" else toString value;
in
{
  power = {
    restartAfterFreeze = lib.mkIf (!host.vm) true;
    sleep = {
      display = 15;
      computer = "never";
    };
  };

  system.defaults = {
    CustomSystemPreferences = {
      # softwareupdated reads the machine-wide plist.
      "/Library/Preferences/com.apple.SoftwareUpdate" = {
        AutomaticCheckEnabled = true;
        AutomaticDownload = true;
        CriticalUpdateInstall = true;
        ConfigDataInstall = true;
        AutomaticallyInstallMacOSUpdates = false;
      };
      "/Library/Preferences/com.apple.commerce".AutoUpdate = true;
    };
    CustomUserPreferences."com.apple.TimeMachine".DoNotOfferNewDisksForBackup = true;
  };

  system.activationScripts.postActivation.text = ''
    # systemsetup only updates the current source. Set both profiles on laptops.
    if /usr/bin/pmset -g batt 2>/dev/null | /usr/bin/grep -w InternalBattery >/dev/null; then
      ${lib.optionalString (sleep.display != null) ''
        /usr/bin/pmset -a displaysleep ${pmsetMinutes sleep.display} || echo "WARNING: Could not set display sleep on all power sources." >&2
      ''}
      ${lib.optionalString (sleep.computer != null) ''
        /usr/bin/pmset -c sleep ${pmsetMinutes sleep.computer} || echo "WARNING: Could not set computer sleep on AC power." >&2
      ''}
      /usr/bin/pmset -b sleep 10 || echo "WARNING: Could not set computer sleep on battery power." >&2
    fi
  '';
}
