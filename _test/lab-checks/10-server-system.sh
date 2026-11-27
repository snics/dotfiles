# shellcheck shell=bash
# Server baseline. Sourced by `_test/nix-lab.sh verify`.
if [[ "$HOST" == lab-mini ]]; then
  skip "computer sleep is disabled" "vm"
  skip "disk sleep is disabled" "vm"
  skip "Power Nap is disabled" "vm"
  skip "restart after a power failure is enabled" "vm"
else
  check "computer sleep is disabled" "pmset -g | grep -Eq '^[[:space:]]+sleep[[:space:]]+0([[:space:]]|$)'"
  check "disk sleep is disabled" "pmset -g | grep -Eq '^[[:space:]]+disksleep[[:space:]]+0([[:space:]]|$)'"
  check "Power Nap is disabled" "pmset -g | grep -Eq '^[[:space:]]+powernap[[:space:]]+0([[:space:]]|$)'"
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

check "guest login is disabled" "test \"\$(defaults read /Library/Preferences/com.apple.loginwindow GuestEnabled)\" = 0"
check "console login is disabled" "test \"\$(defaults read /Library/Preferences/com.apple.loginwindow DisableConsoleAccess)\" = 1"
check_user "Ghostty terminfo is available" "infocmp xterm-ghostty"

# Capture `_test/nix-lab.sh switch lab-mini 2>&1 | tee <file>`, then pass LAB_SWITCH_LOG=<file> to verify.
if [[ "$HOST" == lab-mini ]]; then
  skip "activation warns when FileVault is enabled" "vm"
  if [[ -z "${LAB_SWITCH_LOG:-}" ]]; then
    skip "activation warns when auto-login is unset" "set LAB_SWITCH_LOG to the switch transcript"
  elif grep -Fxq 'WARNING: Automatic login is not configured. Enable it for unattended server restarts.' "$LAB_SWITCH_LOG"; then
    echo "  OK    activation warns when auto-login is unset"
    PASS=$((PASS + 1))
  else
    echo "  FAIL  activation warns when auto-login is unset"
    FAIL=$((FAIL + 1))
  fi
fi
