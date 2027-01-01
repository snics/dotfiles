# shellcheck shell=bash disable=SC2016
# Nod on lab-mini. The Tart guest can check definitions and run the no-secrets path.
[[ "$ROLE" == server ]] || return 0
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
    grep -qxE "    max-file: (\"3\"|$(printf "\\0473\\047"))" "$yaml"
'
check_user "Colima LaunchAgent reloads on settings changes and throttles retries to 60 seconds" '
  plist="$HOME/Library/LaunchAgents/org.nix-community.home.colima-default.plist"
  test "$(plutil -extract KeepAlive.SuccessfulExit raw -expect bool -o - "$plist")" = false &&
    test "$(plutil -extract ThrottleInterval raw -expect integer -o - "$plist")" = 60 &&
    plutil -extract EnvironmentVariables.COLIMA_SETTINGS_HASH raw -expect string -o - "$plist" | grep -Eqx "[a-f0-9]{64}"
'

check_user "The Colima mount directory and Nod log files are ready" '
  mount_dir="$HOME/.local/share/nod/src/deployment/self-host"
  test -d "$mount_dir" && test -w "$mount_dir" || exit 1
  for log in colima-default nod-up nod-backup; do
    test -f "$HOME/Library/Logs/$log.log" || exit 1
  done
'
check_user "Nod watchdog receives the pinned source and the Colima LaunchAgent label" '
  plist="$HOME/Library/LaunchAgents/com.dotfiles.nod-up.plist"
  colima="$HOME/Library/LaunchAgents/org.nix-community.home.colima-default.plist"
  label=$(plutil -extract Label raw -expect string -o - "$colima") || exit 1
  # Home Manager wraps the original arguments in a shell command that waits for the store.
  command=$(plutil -extract ProgramArguments.2 raw -expect string -o - "$plist") || exit 1
  case "$command" in
    *"/nod-up.sh /nix/store/"*" nod-v0.11.4 06ac45b156f514ab4f60ff5d8f19924de22c90ce $label") ;;
    *) exit 1 ;;
  esac
  source_tree=${command##*"/nod-up.sh "}
  source_tree=${source_tree%% *}
  test "$(shasum -a 256 "$source_tree/deployment/self-host/compose.yaml" | cut -d " " -f 1)" = 0ad6af9afef0bce74e92db654025c3f191c624819b6e7320fbf26a82086687a0
'
check_user "Nod watchdog can resolve Colima and Lima with its LaunchAgent PATH" '
  agents="$HOME/Library/LaunchAgents"
  colima_job="$agents/org.nix-community.home.colima-default.plist"
  watchdog="$agents/com.dotfiles.nod-up.plist"
  colima_path=$(plutil -extract EnvironmentVariables.PATH raw -expect string -o - "$colima_job") || exit 1
  watchdog_path=$(plutil -extract EnvironmentVariables.PATH raw -expect string -o - "$watchdog") || exit 1
  colima=$(PATH="$colima_path" command -v colima) &&
    test "$colima" = "$(PATH="$watchdog_path" command -v colima)" &&
    PATH="$watchdog_path" command -v limactl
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

check_user "Nod backup status is quiet at SSH login before secrets are configured" '
  command -v nod-backup-status &&
    [ "$(nod-backup-status)" = "Nod backup is waiting for configuration." ] &&
    [ -z "$(nod-backup-status --warn-only 2>&1)" ] &&
    grep -q "nod-backup-status --warn-only" /etc/zshrc
'
skip "Nod source sync, build, Colima and service recovery, Tailscale Serve and backups" "The lab has no Nod secrets and Tart lacks nested virtualization"
