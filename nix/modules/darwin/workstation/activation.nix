{ config, lib, ... }:
let
  inherit (config.system) primaryUser;
  user = lib.escapeShellArg primaryUser;
  finderPlist = lib.escapeShellArg "${
    config.users.users.${primaryUser}.home
  }/Library/Preferences/com.apple.finder.plist";
in
{
  system.activationScripts.preActivation.text = ''
    workstation_as_user() {
      local uid
      uid=$(/usr/bin/id -u -- ${user}) || return
      /bin/launchctl asuser "$uid" /usr/bin/sudo -H -u ${user} -- "$@"
    }

    workstation_finder_hash() {
      local hash
      # Export through defaults so pending preference writes are included in the comparison.
      if hash=$(workstation_as_user /usr/bin/defaults export com.apple.finder - 2>/dev/null | sha256sum); then
        printf '%s\n' "$hash"
      elif [[ ! -e ${finderPlist} ]]; then
        printf '%s\n' missing
      else
        return 1
      fi
    }

    # System Settings may overwrite preferences from its cache when it quits.
    /usr/bin/pkill -u ${user} -x 'System Settings' || true
    workstation_finder_before=$(workstation_finder_hash) || workstation_finder_before=
  '';

  system.activationScripts.postActivation.text = lib.mkAfter ''
    # Full Disk Access can be unavailable over SSH. Keep these writes best-effort.
    workstation_write_accessibility_default() {
      workstation_as_user /usr/bin/defaults write "$@" || {
        echo "WARNING: Could not write $1 $2 (Full Disk Access may be required)." >&2
        return 1
      }
    }

    workstation_write_accessibility_default com.apple.universalaccess reduceTransparency -bool true || true

    # Mirror the motion setting in Accessibility once the primary write succeeds.
    if workstation_write_accessibility_default com.apple.universalaccess reduceMotion -bool true; then
      workstation_write_accessibility_default com.apple.Accessibility ReduceMotionEnabled -int 1 || true
    fi

    workstation_write_accessibility_default com.apple.universalaccess closeViewScrollWheelToggle -bool true || true
    # 262144 selects Control as the scroll-to-zoom modifier.
    workstation_write_accessibility_default com.apple.universalaccess HIDScrollZoomModifierMask -int 262144 || true
    workstation_write_accessibility_default com.apple.universalaccess closeViewZoomFollowsFocus -bool true || true

    # Refresh after Home Manager's ByHost writes. Running as root resets trackpad settings.
    workstation_as_user /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u ||
      echo "WARNING: Could not refresh workstation settings." >&2

    if [[ -n "$workstation_finder_before" ]] &&
      workstation_finder_after=$(workstation_finder_hash) &&
      [[ "$workstation_finder_before" != "$workstation_finder_after" ]]; then
      /usr/bin/killall -qu ${user} Finder || true
    fi
  '';
}
