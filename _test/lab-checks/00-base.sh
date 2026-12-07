# shellcheck shell=bash disable=SC2016
# Base role — every host. Sourced by `_test/nix-lab.sh verify`; helpers: check, check_not, check_user, skip.
check "LocalHostName is $HOST" "test \"\$(scutil --get LocalHostName)\" = $HOST"
check "HostName is $HOST" "test \"\$(scutil --get HostName)\" = $HOST"
check "a nix-darwin generation is active" "/run/current-system/sw/bin/darwin-version"
check "nix.conf is managed by nix-darwin" "test -L /etc/nix/nix.conf"
check "flakes are enabled" "grep -Eq '^experimental-features = .*flakes' /etc/nix/nix.conf"
# Servers trust only root (the admin account also runs AI agents); workstations add @admin.
if [[ "$ROLE" == server ]]; then
  check "servers trust only root in nix.conf" "grep -Eq '^trusted-users = root\$' /etc/nix/nix.conf"
else
  check "workstations trust @admin in nix.conf" "grep -Eq '^trusted-users = .*@admin' /etc/nix/nix.conf"
fi
check "nix-gc and nix-optimise run from launchd" "test -f /Library/LaunchDaemons/org.nixos.nix-gc.plist -a -f /Library/LaunchDaemons/org.nixos.nix-optimise.plist"
check_user "the login PATH has the user's Nix profiles" \
  "case \":\$PATH:\" in *:/etc/profiles/per-user/$HOST_USER/bin:/run/current-system/sw/bin:*) ;; *) exit 1 ;; esac"
check_user "a login shell finds nix and darwin-rebuild" "command -v nix && command -v darwin-rebuild"
check "Home Manager generation for $HOST_USER is linked" "test -L /Users/$HOST_USER/.local/state/home-manager/gcroots/current-home"
# Workstations follow the automatic time zone (50-workstation-defaults.sh checks none is pinned).
if [[ "$ROLE" == server ]]; then
  check "time zone is Europe/Berlin" "sudo systemsetup -gettimezone | grep -q Europe/Berlin"
fi
# Servers are Nix-only; workstations get Homebrew (casks, MAS) through nix-homebrew.
if [[ "$ROLE" == server ]]; then
  check_not "no Homebrew on the login PATH" "sh -lc 'command -v brew'"
fi

# At boot launchd loads daemons before the Nix volume is mounted. A daemon that starts a store path
# directly fails once ("Missing executable") and is never started again; nix-darwin's `command`
# wraps it in /bin/wait4path /nix/store.
check "no LaunchDaemon starts a Nix store path before /nix is mounted" '
  for plist in /Library/LaunchDaemons/*.plist; do
    program=$(plutil -extract ProgramArguments.0 raw -o - "$plist" 2>/dev/null) ||
      program=$(plutil -extract Program raw -o - "$plist" 2>/dev/null) || continue
    case "$program" in /nix/store/*) echo "$plist" >&2; exit 1 ;; esac
  done
'
