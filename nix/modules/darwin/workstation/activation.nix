{ config, lib, ... }:
let
  inherit (config.system) primaryUser;
  user = lib.escapeShellArg primaryUser;
  defaults = config.system.defaults;
  managed = attrs: lib.attrNames (lib.filterAttrs (_: v: v != null) attrs);

  # Only the keys this configuration manages: Finder writes volatile keys (recent folders,
  # window frames, trash state) all the time, and restarting it aborts running copies.
  finderKeys = lib.escapeShellArgs (
    managed defaults.finder ++ managed (defaults.CustomUserPreferences."com.apple.finder" or { })
  );
  clockKeys = lib.escapeShellArgs (managed defaults.menuExtraClock);
in
{
  system.activationScripts.preActivation.text = ''
    workstation_as_user() {
      local uid
      uid=$(/usr/bin/id -u -- ${user}) || return
      /bin/launchctl asuser "$uid" /usr/bin/sudo -H -u ${user} -- "$@"
    }

    # Hash the current values of the given keys (missing keys count as <unset>). Reads go
    # through defaults so pending writes are included.
    workstation_keys_hash() {
      local domain=$1 key
      shift
      for key in "$@"; do
        printf '%s=' "$key"
        workstation_as_user /usr/bin/defaults read "$domain" "$key" 2>/dev/null || printf '<unset>'
        printf '\n'
      done | sha256sum
    }

    workstation_finder_hash() {
      workstation_keys_hash com.apple.finder ${finderKeys}
    }

    # Control Center owns the clock and the battery percentage (a ByHost key).
    workstation_controlcenter_hash() {
      {
        workstation_keys_hash com.apple.menuextra.clock ${clockKeys}
        workstation_as_user /usr/bin/defaults -currentHost read com.apple.controlcenter BatteryShowPercentage 2>/dev/null || true
      } | sha256sum
    }

    # System Settings may overwrite preferences from its cache when it quits.
    /usr/bin/pkill -u ${user} -x 'System Settings' || true
    workstation_finder_before=$(workstation_finder_hash) || workstation_finder_before=
    workstation_controlcenter_before=$(workstation_controlcenter_hash) || workstation_controlcenter_before=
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

    if [[ -n "$workstation_controlcenter_before" ]] &&
      workstation_controlcenter_after=$(workstation_controlcenter_hash) &&
      [[ "$workstation_controlcenter_before" != "$workstation_controlcenter_after" ]]; then
      /usr/bin/killall -qu ${user} ControlCenter || true
    fi
  '';
}
