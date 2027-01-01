# shellcheck shell=bash disable=SC2016
# Workstation preferences. Sourced by _test/nix-lab.sh verify.
[[ "$ROLE" == workstation ]] || return 0

check_workstation_default() {
  local domain=$1 key=$2 expected=$3 read_command
  shift 3
  printf -v read_command '%q ' /usr/bin/defaults "$@" read "$domain" "$key"
  check_user "$domain $key = $expected" "actual=\$($read_command) && test \"\$actual\" = $(printf '%q' "$expected")"
}

workstation_switch_warned() {
  [[ -s "${LAB_SWITCH_LOG:-}" ]] && grep -Fxq "$1" "$LAB_SWITCH_LOG"
}

workstation_accessibility_refused() {
  workstation_switch_warned "WARNING: Could not write $1 $2 (Full Disk Access may be required)."
}

check_workstation_accessibility() {
  if workstation_accessibility_refused "$1" "$2"; then
    skip "$1 $2" "write refused during activation"
  else
    check_workstation_default "$1" "$2" "$3"
  fi
}

check_workstation_default NSGlobalDomain AppleInterfaceStyle Dark
check_not "wallpaper tinting keeps its default" 'test "$(defaults read -g AppleReduceDesktopTinting 2>/dev/null)" = 1'
check_workstation_accessibility com.apple.universalaccess reduceTransparency 1
check_workstation_accessibility com.apple.universalaccess reduceMotion 1
if workstation_accessibility_refused com.apple.universalaccess reduceMotion; then
  skip "com.apple.Accessibility ReduceMotionEnabled" "the primary Reduce Motion write was refused"
else
  check_workstation_accessibility com.apple.Accessibility ReduceMotionEnabled 1
fi
check_workstation_accessibility com.apple.universalaccess closeViewScrollWheelToggle 1
check_workstation_accessibility com.apple.universalaccess HIDScrollZoomModifierMask 262144
check_workstation_accessibility com.apple.universalaccess closeViewZoomFollowsFocus 1

check_workstation_default com.apple.WindowManager GloballyEnabled 0
check_workstation_default com.apple.WindowManager StandardHideWidgets 1
check_workstation_default com.apple.WindowManager EnableStandardClickToShowDesktop 0
# The types macOS writes itself (a boolean and an integer on pikachu).
check_user "AppleMetricUnits keeps its boolean type" 'test "$(defaults read-type -g AppleMetricUnits)" = "Type is boolean"'
check_user "EnableStandardClickToShowDesktop keeps its integer type" \
  'test "$(defaults read-type com.apple.WindowManager EnableStandardClickToShowDesktop)" = "Type is integer"'
check_workstation_default com.apple.screencapture show-thumbnail 0
check_workstation_default com.apple.screencapture location "/Users/$HOST_USER/Documents/Screenshots"
check_workstation_default com.apple.screencapture disable-shadow 1
if workstation_switch_warned 'WARNING: Could not create the Screenshots directory in Documents.'; then
  skip "the screenshot save directory exists" "creation refused during activation"
else
  check_user "the screenshot save directory exists" 'test -d "$HOME/Documents/Screenshots"'
fi

check_workstation_default NSGlobalDomain com.apple.swipescrolldirection 0
check_workstation_default NSGlobalDomain com.apple.mouse.tapBehavior 1
check_workstation_default NSGlobalDomain com.apple.mouse.tapBehavior 1 -currentHost
check_workstation_default NSGlobalDomain AppleKeyboardUIMode 2
check_workstation_default NSGlobalDomain ApplePressAndHoldEnabled 0
check_workstation_default NSGlobalDomain KeyRepeat 1
check_workstation_default NSGlobalDomain InitialKeyRepeat 10

# The VM can read both trackpad domains even without trackpad hardware.
for ws_trackpad in com.apple.AppleMultitouchTrackpad com.apple.driver.AppleBluetoothMultitouch.trackpad; do
  check_workstation_default "$ws_trackpad" TrackpadRightClick 1
  check_workstation_default "$ws_trackpad" TrackpadThreeFingerDrag 1
  check_workstation_default "$ws_trackpad" TrackpadThreeFingerHorizSwipeGesture 0
  check_workstation_default "$ws_trackpad" TrackpadThreeFingerVertSwipeGesture 0
  check_workstation_default "$ws_trackpad" TrackpadFourFingerHorizSwipeGesture 2
  check_workstation_default "$ws_trackpad" TrackpadFourFingerVertSwipeGesture 2
done
# System Settings mirrors the gestures in the ByHost global domain.
check_workstation_default NSGlobalDomain com.apple.trackpad.threeFingerDragGesture 1 -currentHost
check_workstation_default NSGlobalDomain com.apple.trackpad.threeFingerHorizSwipeGesture 0 -currentHost
check_workstation_default NSGlobalDomain com.apple.trackpad.threeFingerVertSwipeGesture 0 -currentHost
check_workstation_default NSGlobalDomain com.apple.trackpad.fourFingerHorizSwipeGesture 2 -currentHost
check_workstation_default NSGlobalDomain com.apple.trackpad.fourFingerVertSwipeGesture 2 -currentHost
# Undecided values keep the MacBook's live state.
check_workstation_default com.apple.menuextra.clock ShowDate 0
check_workstation_default com.apple.ActivityMonitor OpenMainWindow 0
check_workstation_default NSGlobalDomain com.apple.springing.delay 0
# nix-darwin never deletes keys, so assert on what the generation writes, not on the VM state.
check_not "tap to click is not managed" "grep -Eq \"'Clicking'|tapBehavior.*Clicking\" /run/current-system/activate"
check_not "inline predictive text is not managed" "grep -q NSAutomaticInlinePredictionEnabled /run/current-system/activate"
check_user "workstations follow the automatic time zone (none pinned)" \
  "! grep -q 'settimezone' /run/current-system/activate"
check_workstation_default com.apple.controlcenter BatteryShowPercentage 1 -currentHost
check_workstation_default com.apple.ImageCapture disableHotPlug 1 -currentHost
# Download quarantine and disk image verification stay at the macOS defaults.
check_workstation_default com.apple.LaunchServices LSQuarantine 1
for ws_diskimages_key in skip-verify skip-verify-locked skip-verify-remote; do
  check_workstation_default com.apple.frameworks.diskimages "$ws_diskimages_key" 0
done

# The native option "Other" is serialized as PfLo in Finder's preferences.
check_workstation_default com.apple.finder NewWindowTarget PfLo
check_workstation_default com.apple.finder NewWindowTargetPath "file:///Users/$HOST_USER/Projects/"
check_user "the Finder start folder exists" 'test -d "$HOME/Projects"'
for ws_finder_key in FXRemoveOldTrashItems ShowHardDrivesOnDesktop ShowExternalHardDrivesOnDesktop \
  ShowRemovableMediaOnDesktop ShowMountedServersOnDesktop AppleShowAllFiles ShowStatusBar \
  ShowPathbar _FXShowPosixPathInTitle _FXSortFoldersFirst _FXSortFoldersFirstOnDesktop QuitMenuItem; do
  check_workstation_default com.apple.finder "$ws_finder_key" 1
done
check_workstation_default NSGlobalDomain AppleShowAllExtensions 1
check_workstation_default com.apple.finder FXPreferredViewStyle Nlsv
check_workstation_default com.apple.finder FXDefaultSearchScope SCcf
check_workstation_default com.apple.finder FXEnableExtensionChangeWarning 0
check_user "the user's Library directory has no hidden flag" '
  test -d "$HOME/Library" &&
  flags=$(/usr/bin/stat -f "%Sf" "$HOME/Library") &&
  case ",$flags," in *,hidden,*) false ;; *) true ;; esac
'

# softwareupdated drops AutomaticCheckEnabled from the plist after a reboot; ask it for the state.
check "macOS updates are checked automatically" "sudo -n softwareupdate --schedule | grep -q 'turned on'"
for ws_update_key in AutomaticDownload CriticalUpdateInstall ConfigDataInstall; do
  check_workstation_default /Library/Preferences/com.apple.SoftwareUpdate "$ws_update_key" 1
done
check_workstation_default /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 0

check_workstation_power_profile() {
  local profile=$1 minutes=$2
  check "$profile profile has display sleep 15 and computer sleep $minutes" \
    "settings=\$(/usr/bin/pmset -g custom) && printf '%s\n' \"\$settings\" | /usr/bin/awk -v heading=$(printf '%q' "$profile:") -v minutes=$minutes '
      \$0 == heading { selected = 1; next }
      /^[^[:space:]]/ { selected = 0 }
      selected && \$1 == \"displaysleep\" { display = \$2 == 15 }
      selected && \$1 == \"sleep\" { sleep = \$2 == minutes }
      END { exit !(display && sleep) }
    '"
}
check_workstation_power_profile "AC Power" 0
if run '/usr/bin/pmset -g batt | /usr/bin/grep -qw InternalBattery' 2>/dev/null; then
  check_workstation_power_profile "Battery Power" 10
else
  skip "battery profile has display sleep 15 and computer sleep 10" "no battery"
fi

ws_login_text=$(python3 -c '
import sys, tomllib
with open(sys.argv[1], "rb") as registry:
    host = tomllib.load(registry)[sys.argv[2]]
print(host.get("loginwindowText", "If found, please contact the owner"), end="")
' "$REPO/nix/hosts/hosts.toml" "$HOST")
check_workstation_default /Library/Preferences/com.apple.loginwindow LoginwindowText "$ws_login_text"

# The five-minute delay is the existing laptop setting. It can differ in a fresh VM.
check_user "activation leaves the screen lock delay alone" '
  test -r /run/current-system/activate &&
  ! grep -Eq "sysadminctl.*-screenLock|defaults write com[.]apple[.]screensaver .*askForPassword" /run/current-system/activate
'
check "sudo config includes Touch ID, Apple Watch, and ignore_ssh" '
  grep -Eq "pam_reattach[.]so ignore_ssh$" /etc/pam.d/sudo_local &&
  grep -Eq "pam_tid[.]so$" /etc/pam.d/sudo_local &&
  grep -Eq "pam_watchid[.]so$" /etc/pam.d/sudo_local
'

if [[ "$HOST" == lab-workstation ]]; then
  skip "startup chime is off" "no writable NVRAM"
  check "FileVault is off in the lab" 'test "$(sudo -n /usr/bin/fdesetup isactive)" = false'
  if workstation_switch_warned 'WARNING: FileVault is off. Enable it on this workstation.'; then
    echo "  OK    activation warns that FileVault is off"
    PASS=$((PASS + 1))
  else
    echo "  FAIL  FileVault-off warning is missing from the switch transcript"
    FAIL=$((FAIL + 1))
  fi
fi
