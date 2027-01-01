{ lib, ... }:
{
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if [[ "$(/usr/bin/fdesetup isactive 2>/dev/null)" == true ]]; then
      printf '%s\n' 'WARNING: FileVault is enabled. Disable it for unattended server restarts.' >&2 || true
    fi
    if [[ -z "$(/usr/bin/defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null)" ]]; then
      printf '%s\n' 'WARNING: Automatic login is not configured. Enable it for unattended server restarts.' >&2 || true
    fi
  '';
}
