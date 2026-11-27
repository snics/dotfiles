# shellcheck shell=bash disable=SC2016
# Server baseline. Sourced by `_test/nix-lab.sh verify`.
# Sleep timers and pmset apply in the lab too; restart-after-power-failure needs hardware.
check "computer sleep is disabled" "pmset -g | grep -Eq '^[[:space:]]+sleep[[:space:]]+0([[:space:]]|$)'"
check "disk sleep is disabled" "pmset -g | grep -Eq '^[[:space:]]+disksleep[[:space:]]+0([[:space:]]|$)'"
check "Power Nap is off (or unsupported on this Mac)" \
  "pmset -g | grep -Eq '^[[:space:]]+powernap[[:space:]]+0([[:space:]]|$)' || ! pmset -g cap | grep -qw powernap"
if [[ "$HOST" == lab-mini ]]; then
  skip "restart after a power failure is enabled" "vm"
else
  check "restart after a power failure is enabled" "sudo -n systemsetup -getrestartpowerfailure | grep -Eq ':[[:space:]]+On$'"
fi

check "macOS updates are checked automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticCheckEnabled)\" = 1"
check "macOS updates download automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload)\" = 1"
check "macOS updates require a manual install" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates)\" = 0"
check "critical updates install automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall)\" = 1"
check "security configuration data installs automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall)\" = 1"

check "SSH rejects root login" "sudo -n /usr/sbin/sshd -T | grep -Fxq 'permitrootlogin no'"
check "SSH allows only $HOST_USER" "test \"\$(sudo -n /usr/sbin/sshd -T | awk '\$1 == \"allowusers\"')\" = 'allowusers $HOST_USER'"
if [[ "$HOST" == lab-mini ]]; then
  check "SSH password authentication is available before adding fleet keys" "sudo -n /usr/sbin/sshd -T | grep -Fxq 'passwordauthentication yes'"
fi
check "fleet sudoers grants passwordless darwin-rebuild only" \
  "test \"\$(sudo -n awk '/^[[:space:]]*#/ { next } /NOPASSWD[[:space:]]*:/' /etc/sudoers.d/10-nix-darwin-extra-config)\" = '$HOST_USER ALL=(root) NOPASSWD: /run/current-system/sw/bin/darwin-rebuild'"

check "the nix-darwin sudoers file (deploy rule) parses" "sudo -n visudo -c -f /etc/sudoers.d/10-nix-darwin-extra-config"

check "guest login is disabled" "test \"\$(defaults read /Library/Preferences/com.apple.loginwindow GuestEnabled)\" = 0"
check "console login is disabled" "test \"\$(defaults read /Library/Preferences/com.apple.loginwindow DisableConsoleAccess)\" = 1"
check_user "Ghostty terminfo is available" "infocmp xterm-ghostty"

# Activation warnings, asserted against the transcript `_test/nix-lab.sh switch` saves
# ($LAB_SWITCH_LOG). The warning must appear exactly when the VM really lacks auto-login.
if [[ "$HOST" == lab-mini ]]; then
  skip "activation warns when FileVault is enabled" "vm"
  autologin_warning='WARNING: Automatic login is not configured. Enable it for unattended server restarts.'
  if [[ ! -s "${LAB_SWITCH_LOG:-}" ]]; then
    skip "activation warns exactly when auto-login is unset" "no switch transcript; run switch first"
  elif run 'test -n "$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null)"' 2>/dev/null; then
    if grep -Fxq "$autologin_warning" "$LAB_SWITCH_LOG"; then
      echo "  FAIL  no auto-login warning when auto-login is set"; FAIL=$((FAIL + 1))
    else
      echo "  OK    no auto-login warning when auto-login is set"; PASS=$((PASS + 1))
    fi
  elif grep -Fxq "$autologin_warning" "$LAB_SWITCH_LOG"; then
    echo "  OK    activation warns when auto-login is unset"; PASS=$((PASS + 1))
  else
    echo "  FAIL  activation warns when auto-login is unset"; FAIL=$((FAIL + 1))
  fi
fi

# Without fleet keys the evaluation must say why password SSH is still on.
if [[ "$HOST" == lab-mini && -s "${LAB_SWITCH_LOG:-}" ]]; then
  if grep -Fq 'SSH password authentication remains enabled' "$LAB_SWITCH_LOG"; then
    echo "  OK    evaluation warns that password SSH stays on without fleet keys"; PASS=$((PASS + 1))
  else
    echo "  FAIL  evaluation warns that password SSH stays on without fleet keys"; FAIL=$((FAIL + 1))
  fi
fi
