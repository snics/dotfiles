{
  config,
  host,
  lib,
  pkgs,
  ...
}:
let
  sudoLocal = config.security.pam.services.sudo_local;
in
{
  # Retain Touch ID and Apple Watch while skipping bootstrap-session reattachment over SSH.
  security.pam.services.sudo_local.text = lib.mkForce (
    lib.concatLines (
      lib.optional sudoLocal.reattach "auth       optional       ${pkgs.pam-reattach}/lib/pam/pam_reattach.so ignore_ssh"
      ++ lib.optional sudoLocal.touchIdAuth "auth       sufficient     pam_tid.so"
      ++ lib.optional sudoLocal.watchIdAuth "auth       sufficient     ${pkgs.pam-watchid}/lib/pam_watchid.so"
    )
  );

  system.defaults = {
    loginwindow.LoginwindowText =
      if host.loginwindowText == null then "If found, please contact the owner" else host.loginwindowText;
    CustomSystemPreferences."/Library/Preferences/com.apple.loginwindow" = {
      AdminHostInfo = "HostName";
      showInputMenu = true;
    };
  };

  # Screen lock delay is managed in System Settings.
  system.activationScripts.postActivation.text = ''
    if [[ "$(/usr/bin/fdesetup isactive 2>/dev/null)" == false ]]; then
      echo "WARNING: FileVault is off. Enable it on this workstation." >&2
    fi
  '';
}
