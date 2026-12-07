# shellcheck shell=bash
# shellcheck disable=SC2016 # The commands are expanded by the guest shell.
# Workstation desktop: Dock, fonts, AeroSpace, firewall. Sourced by `_test/nix-lab.sh verify`.
# The lab VM lacks most Dock apps (casks stay light), so Dock checks compare what nix-darwin
# wrote into the Dock preferences, never which apps are installed or running.
[[ "$ROLE" == workstation ]] || return 0

# Like check_user, but bash: the Dock parser below needs bash expansions.
check_bash() { check "$1" "bash -lc $(printf '%q' "$2")"; }

# Compares one Dock array ($key) between the evaluated Nix config and the live Dock preferences.
# The Dock may rewrite plain app paths as file:// URLs (encoded, with a trailing slash), so both
# sides are reduced to one line per tile: the spacer type, or the decoded path (folders add
# view, display and sort).
dock_compare='
set -euo pipefail
shopt -s inherit_errexit
want=$(mktemp) live=$(mktemp)
trap '\''rm -f "$want" "$live"'\'' EXIT
nix eval --json "path:$HOME/.dotfiles/nix#darwinConfigurations.$host.config.system.defaults.dock" \
  --apply "d: { inherit (d) persistent-apps persistent-others; }" >"$want"
defaults export com.apple.dock "$live"
tiles() {
  local file=$1 n i t type url path
  n=$(plutil -extract "$key" raw -expect array -o - "$file")
  # An empty or missing array would compare equal on both sides and prove nothing.
  [[ $n =~ ^[1-9][0-9]*$ ]] || { echo "$file: $key is empty" >&2; return 1; }
  for ((i = 0; i < n; i++)); do
    t="$key.$i"
    type=$(plutil -extract "$t.tile-type" raw -o - "$file" 2>/dev/null) || type=
    case $type in
      spacer-tile | small-spacer-tile) echo "$type"; continue ;;
    esac
    url=$(plutil -extract "$t.tile-data.file-data._CFURLString" raw -o - "$file")
    path=${url#file://}
    path=${path%/}
    path=$(printf "%b" "${path//%/\\x}")
    if [[ $type == directory-tile ]]; then
      for field in showas displayas arrangement; do
        path+="|$(plutil -extract "$t.tile-data.$field" raw -o - "$file")"
      done
    fi
    echo "$path"
  done
}
want_tiles=$(tiles "$want")
live_tiles=$(tiles "$live")
test "$want_tiles" = "$live_tiles"
'
check_bash "the Dock lists the configured apps and spacers in order" \
  "host=$HOST key=persistent-apps
$dock_compare"
check_bash "the Dock lists the configured folders with their view, display and sort" \
  "host=$HOST key=persistent-others
$dock_compare"
check "the Dock folders exist (no '?' tiles)" 'test -d "$HOME/Projects" && test -d "$HOME/Downloads"'
check "Dock icon size is 49" 'test "$(defaults read com.apple.dock tilesize)" = 49'
check "the Dock stays visible (no auto-hide)" 'test "$(defaults read com.apple.dock autohide)" = 0'
check "hot corners: off, Notification Center, Desktop, Mission Control" '
  test "$(defaults read com.apple.dock wvous-tl-corner)" = 1 &&
    test "$(defaults read com.apple.dock wvous-tr-corner)" = 12 &&
    test "$(defaults read com.apple.dock wvous-bl-corner)" = 4 &&
    test "$(defaults read com.apple.dock wvous-br-corner)" = 2
'
check "hot corners fire without a modifier key" '
  for corner in tl tr bl br; do
    test "$(defaults read com.apple.dock "wvous-$corner-modifier")" = 0 || exit 1
  done
'
check "Dock icons do not bounce" 'test "$(defaults read com.apple.dock no-bouncing)" = 1'

check_user "every Nix font package is installed in /Library/Fonts/Nix Fonts" "
  names=\$(nix eval --raw \"path:\$HOME/.dotfiles/nix#darwinConfigurations.$HOST.config.fonts.packages\" \
    --apply 'ps: builtins.concatStringsSep \" \" (map (p: baseNameOf (toString p)) ps)') || exit 1
  test -n \"\$names\" || exit 1
  for name in \$names; do
    test -d \"/Library/Fonts/Nix Fonts/\$name\" || exit 1
  done
"
check "Lilex Nerd Font (Ghostty, Zed, T3 Code) is installed" \
  'find "/Library/Fonts/Nix Fonts" -name LilexNerdFont-Regular.ttf | grep -q .'

check_user "the aerospace CLI is on the login PATH" 'command -v aerospace'
check "the AeroSpace agent is loaded in the GUI session" \
  'launchctl print "gui/$(id -u)/org.nixos.aerospace" >/dev/null'
check_user "the AeroSpace agent keeps AeroSpace alive and passes the Nix config" '
  plist="$HOME/Library/LaunchAgents/org.nixos.aerospace.plist"
  test "$(plutil -extract KeepAlive raw -expect bool -o - "$plist")" = true &&
    test "$(plutil -extract RunAtLoad raw -expect bool -o - "$plist")" = true &&
    plutil -extract ProgramArguments.2 raw -o - "$plist" |
      grep -Eq "/AeroSpace[.]app/Contents/MacOS/AeroSpace --config-path /nix/store/[^ ]+-aerospace[.]toml\$"
'
check_user "the AeroSpace config binds only Hyper chords in the main mode" '
  plist="$HOME/Library/LaunchAgents/org.nixos.aerospace.plist"
  command=$(plutil -extract ProgramArguments.2 raw -o - "$plist") || exit 1
  config=${command##*--config-path }
  grep -qx "config-version = 2" "$config" &&
    grep -qx "cmd-alt-ctrl-shift-h = \"focus left\"" "$config" &&
    grep -qx "cmd-alt-ctrl-shift-m = \"mode move\"" "$config" &&
    awk '\''/^\[/ { main = ($0 == "[mode.main.binding]"); next }
      main && / = / { n++; if ($1 !~ /^cmd-alt-ctrl-shift-/) bad++ }
      END { exit !(n > 0 && bad == 0) }'\'' "$config"
'
# AeroSpace needs the Accessibility permission, which only a person can grant (TCC). Until then it
# keeps running but waits before it loads the config and opens its socket (initAppBundle.swift), so
# the only state that may skip is "running, no socket". A dead process fails.
if run 'sh -lc "aerospace list-workspaces --focused"' >/dev/null 2>&1; then
  check_user "AeroSpace runs with the config from its launch agent" '
    plist="$HOME/Library/LaunchAgents/org.nixos.aerospace.plist"
    command=$(plutil -extract ProgramArguments.2 raw -o - "$plist") || exit 1
    want=${command##*--config-path }
    test "$(aerospace config --config-path)" = "$want"
  '
  check_user "AeroSpace accepts the generated config without errors or warnings" '
    out=$(aerospace reload-config --dry-run --no-gui 2>&1) && test -z "$out"
  '
elif run 'pgrep -qx -u "$(id -u)" AeroSpace' >/dev/null 2>&1; then
  for ws_aerospace_check in "AeroSpace runs with the config from its launch agent" \
    "AeroSpace accepts the generated config without errors or warnings"; do
    skip "$ws_aerospace_check" "AeroSpace waits for Accessibility — grant it in the VM to run this check"
  done
else
  check "AeroSpace is running (waiting for Accessibility or serving its socket)" false
fi
check "one Space spans all displays (AeroSpace)" 'test "$(defaults read com.apple.spaces spans-displays)" = 1'
check "Mission Control groups windows by app (AeroSpace)" 'test "$(defaults read com.apple.dock expose-group-apps)" = 1'
check "Stage Manager and macOS window tiling are off (AeroSpace)" '
  for key in GloballyEnabled EnableTilingByEdgeDrag EnableTopTilingByEdgeDrag EnableTilingOptionAccelerator; do
    test "$(defaults read com.apple.WindowManager "$key")" = 0 || exit 1
  done
'

check "the application firewall is on, in stealth mode" '
  state=$(/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate --getstealthmode) &&
    printf "%s\n" "$state" | grep -q "State = 1" &&
    printf "%s\n" "$state" | grep -Eiq "stealth mode (is on|enabled)"
'
check "the firewall does not block all incoming connections" \
  '/usr/libexec/ApplicationFirewall/socketfilterfw --getblockall | grep -q disabled'
check "the firewall lets built-in and downloaded signed software accept connections" '
  test "$(/usr/libexec/ApplicationFirewall/socketfilterfw --getallowsigned | grep -c ENABLED)" = 2
'
