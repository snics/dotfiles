# shellcheck shell=bash disable=SC2016
# Nod on lab-mini. The Tart guest can check definitions and run the no-secrets path.
check_user "Colima and Docker are on the login PATH" 'command -v colima && command -v docker'
check_user "Docker discovers the Compose and Buildx plugins" 'docker compose version && docker buildx version'

check_user "Colima uses vz, virtiofs and Docker with 4 CPUs, 8 GB RAM and 120 GB disk" '
  yaml="$HOME/.colima/default/colima.yaml"
  for setting in "vmType: vz" "mountType: virtiofs" "runtime: docker" "cpu: 4" "memory: 8" "disk: 120"; do
    grep -qxF "$setting" "$yaml" || exit 1
  done
'
check_user "Colima mounts only the Nod self-host directory, read-only" '
  awk -v location="$HOME/.local/share/nod/src/deployment/self-host" '\''
    /^mounts:$/ { mounts = 1; next }
    /^[^[:space:]-]/ { mounts = 0 }
    mounts && $1 == "-" { entries++ }
    mounts && $2 == "location:" && $3 == location { directory = 1 }
    mounts && $1 == "writable:" && $2 == "false" { readonly = 1 }
    END { exit !(entries == 1 && directory && readonly) }
  '\'' "$HOME/.colima/default/colima.yaml"
'
check_user "Colima configures Docker local logs with rotation" '
  yaml="$HOME/.colima/default/colima.yaml"
  grep -qxF "  log-driver: local" "$yaml" &&
    grep -qxF "    max-size: 10m" "$yaml" &&
    tr -d "\042\047" < "$yaml" | grep -qxF "    max-file: 3"
'
check_user "Colima LaunchAgent restarts on failure with a 60-second throttle" '
  plist="$HOME/Library/LaunchAgents/org.nix-community.home.colima-default.plist"
  test "$(plutil -extract KeepAlive.SuccessfulExit raw -expect bool -o - "$plist")" = false &&
    test "$(plutil -extract ThrottleInterval raw -expect integer -o - "$plist")" = 60
'

check_user "Nod source and compose.yaml match nod-v0.10.1" '
  nod="$HOME/.local/share/nod"
  test "$(cat "$nod/source-version")" = nod-v0.10.1 &&
    test "$(cat "$nod/src/deployment/self-host/source-revision")" = d40b2663ae28066f51baaecb4fff90b883c70bff &&
    test "$(shasum -a 256 "$nod/src/deployment/self-host/compose.yaml" | cut -d " " -f 1)" = 0ad6af9afef0bce74e92db654025c3f191c624819b6e7320fbf26a82086687a0 &&
    test -w "$nod/src/deployment/self-host/compose.yaml"
'
check_user "Nod watchdog and backup LaunchAgents are loaded" '
  domain="gui/$(id -u)"
  launchctl print "$domain/com.dotfiles.nod-up" && launchctl print "$domain/com.dotfiles.nod-backup"
'
check_user "Nod watchdog runs every five minutes and backups run at 03:30" '
  agents="$HOME/Library/LaunchAgents"
  test "$(plutil -extract RunAtLoad raw -expect bool -o - "$agents/com.dotfiles.nod-up.plist")" = true &&
    test "$(plutil -extract StartInterval raw -expect integer -o - "$agents/com.dotfiles.nod-up.plist")" = 300 &&
    test "$(plutil -extract StartCalendarInterval.0.Hour raw -expect integer -o - "$agents/com.dotfiles.nod-backup.plist")" = 3 &&
    test "$(plutil -extract StartCalendarInterval.0.Minute raw -expect integer -o - "$agents/com.dotfiles.nod-backup.plist")" = 30
'
check_user "Nod watchdog waits for secrets and exits successfully" '
  grep -qF "waiting for secrets" "$HOME/Library/Logs/nod-up.log" &&
    launchctl print "gui/$(id -u)/com.dotfiles.nod-up" | grep -Eq "^[[:space:]]*last exit code = 0([[:space:]]|$)"
'
check_user "Lab has no Nod .env or dangling secret link" '
  nod="$HOME/.local/share/nod"
  for file in "$nod/env/.env" "$nod/src/deployment/self-host/.env"; do
    test ! -e "$file" && test ! -L "$file" || exit 1
  done
'

skip "Nod build, port recovery, Tailscale Serve and backups" "Tart lacks nested virtualization"
