# shellcheck shell=bash disable=SC2016
# Server baseline. Sourced by `_test/nix-lab.sh verify`.
# Sleep timers and pmset apply in the lab too; restart-after-power-failure needs hardware.
[[ "$ROLE" == server ]] || return 0
check "computer sleep is disabled" "pmset -g | grep -Eq '^[[:space:]]+sleep[[:space:]]+0([[:space:]]|$)'"
check "disk sleep is disabled" "pmset -g | grep -Eq '^[[:space:]]+disksleep[[:space:]]+0([[:space:]]|$)'"
check "Power Nap is off (or unsupported on this Mac)" \
  "pmset -g | grep -Eq '^[[:space:]]+powernap[[:space:]]+0([[:space:]]|$)' || ! pmset -g cap | grep -qw powernap"
if [[ "$HOST" == lab-mini ]]; then
  skip "restart after a power failure is enabled" "vm"
else
  check "restart after a power failure is enabled" "sudo -n systemsetup -getrestartpowerfailure | grep -Eq ':[[:space:]]+On$'"
fi

# softwareupdated drops AutomaticCheckEnabled from the plist after a reboot; ask it for the state.
check "macOS updates are checked automatically" "sudo -n softwareupdate --schedule | grep -q 'turned on'"
check "macOS updates download automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload)\" = 1"
check "macOS updates require a manual install" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates)\" = 0"
check "critical updates install automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall)\" = 1"
check "security configuration data installs automatically" "test \"\$(defaults read /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall)\" = 1"

# sshd -T prints keywords in lower case on macOS 26 and in CamelCase from
# OpenSSH 10.5 (macOS 27): compare them case-insensitively.
check "SSH rejects root login" "sudo -n /usr/sbin/sshd -T | grep -Fixq 'permitrootlogin no'"
check "SSH allows only $HOST_USER" "test \"\$(sudo -n /usr/sbin/sshd -T | awk 'tolower(\$1) == \"allowusers\" { \$1 = \"allowusers\"; print }')\" = 'allowusers $HOST_USER'"
# Password SSH stays on only until the host's user has a fleet key (nix/keys/ssh/<user>/*.pub).
srv_fleet_keys=no
for srv_pub in "$REPO/nix/keys/ssh/$HOST_USER"/*.pub; do
  if [[ -f "$srv_pub" ]]; then srv_fleet_keys=yes; fi
done
if [[ "$srv_fleet_keys" == yes ]]; then
  check "SSH refuses passwords once $HOST_USER has fleet keys" \
    "sudo -n /usr/sbin/sshd -T | grep -Fixq 'passwordauthentication no' && sudo -n /usr/sbin/sshd -T | grep -Fixq 'kbdinteractiveauthentication no'"
else
  check "SSH password authentication is available before adding fleet keys" "sudo -n /usr/sbin/sshd -T | grep -Fixq 'passwordauthentication yes'"
fi
check "fleet sudoers grants passwordless fleet-apply only" \
  "test \"\$(sudo -n awk '/^[[:space:]]*#/ { next } /NOPASSWD[[:space:]]*:/' /etc/sudoers.d/10-nix-darwin-extra-config)\" = '$HOST_USER ALL=(root) NOPASSWD: /run/current-system/sw/bin/fleet-apply'"
check "fleet-apply rejects anything but a full commit sha" \
  "sudo -n /run/current-system/sw/bin/fleet-apply main 2>&1 | grep -q 'usage: sudo fleet-apply'"
# Clones the public repo into /var/lib/fleet/dotfiles (root-owned); an unknown commit must be refused.
check "fleet-apply refuses a commit that is not on the fleet repo" \
  "sudo -n /run/current-system/sw/bin/fleet-apply 0000000000000000000000000000000000000000 2>&1 | grep -q 'is not on any branch'"
# 552b21dd is on github.com/snics/dotfiles master but unsigned: pushed is not enough.
check "fleet-apply refuses a pushed but unsigned commit" \
  "sudo -n /run/current-system/sw/bin/fleet-apply 552b21ddcf8bc4bb622d1cbf68f57732c8e51b7d 2>&1 | grep -q 'not signed by a deploy signer'"
check "fleet-apply's clone is root-owned" "test \"\$(/usr/bin/stat -f %Su /var/lib/fleet/dotfiles)\" = root"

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

# Without fleet keys the evaluation must say why password SSH is still on. Ask the
# evaluator directly: a switch transcript misses the warning when the eval cache is warm.
srv_warnings="/nix/var/nix/profiles/default/bin/nix --extra-experimental-features 'nix-command flakes' eval --json 'path:/Users/$HOST_USER/.dotfiles/nix#darwinConfigurations.$HOST.config.warnings'"
if [[ "$srv_fleet_keys" == yes ]]; then
  check_not "evaluation no longer warns about password SSH (fleet keys present)" \
    "$srv_warnings | grep -q 'SSH password authentication remains enabled'"
else
  check "evaluation warns that password SSH stays on without fleet keys" \
    "$srv_warnings | grep -q 'SSH password authentication remains enabled'"
fi

# Root git must ignore the admin user's git config. Plant a post-checkout hook through
# core.hooksPath in the (linked) ~/.gitconfig, run fleet-apply on a pushed, signed commit
# (master's 610601ce — its switch then fails because master has no lab-mini host), and make
# sure the hook did not run.
check "fleet-apply accepts a pushed, signed commit and ignores the user's git hooks" '
  hooks=$HOME/.fleet-pwn-hooks; flag=/tmp/fleet-apply-pwned; cfg=$HOME/.dotfiles/git/.gitconfig
  sudo rm -f "$flag"; mkdir -p "$hooks"
  printf "#!/bin/sh\ntouch %s\n" "$flag" >"$hooks/post-checkout"; chmod +x "$hooks/post-checkout"
  cp "$cfg" "$cfg.bak"; printf "[core]\n\thooksPath = %s\n" "$hooks" >>"$cfg"
  out=$(sudo -n /run/current-system/sw/bin/fleet-apply 610601ceb62117a374627e98d449f25812a9e5b5 2>&1)
  mv "$cfg.bak" "$cfg"; rm -rf "$hooks"
  printf "%s" "$out" | grep -q "fleet-apply: switching" && test ! -e "$flag"
'

check "newsyslog rotates the fleet logs" \
  "grep -q '/Library/Logs/nod-up.log' /etc/newsyslog.d/dotfiles.conf && sudo -n newsyslog -n -f /etc/newsyslog.d/dotfiles.conf"

