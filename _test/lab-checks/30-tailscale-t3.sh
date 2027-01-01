# shellcheck shell=bash
# Server access and AI tools. Sourced by _test/nix-lab.sh verify.
# Commands passed to check expand in the guest shell.
# shellcheck disable=SC2016
[[ "$ROLE" == server ]] || return 0
check "tailscaled is running in the system launchd domain" \
  "sudo launchctl print system/com.tailscale.tailscaled | grep -Eq '^[[:space:]]*state = running$'"
check "tailscaled has KeepAlive enabled" \
  'test "$(/usr/libexec/PlistBuddy -c "Print :KeepAlive" /Library/LaunchDaemons/com.tailscale.tailscaled.plist)" = true'
check_user "the Tailscale CLI and running daemon match the fleet package version" "
  set -o pipefail
  expected=\$(nix eval --raw \"path:\$HOME/.dotfiles/nix#darwinConfigurations.$HOST.config.services.tailscale.package.version\") &&
  sudo /run/current-system/sw/bin/tailscale version --daemon --json |
    jq -e --arg expected \"\$expected\" '.short == \$expected and (.daemonLong | split(\"-\")[0]) == \$expected'
"

if [[ "$HOST" == lab-mini ]]; then
  check_user "tailscaled reports NeedsLogin and tailscale-ready reports unavailable" '
    set -o pipefail
    command -v tailscale-ready >/dev/null &&
      sudo /run/current-system/sw/bin/tailscale status --json --peers=false |
        jq -e ".BackendState == \"NeedsLogin\"" >/dev/null &&
      ! tailscale-ready
  '
  check_user "Tailscale SSH is disabled in the lab profile" '
    set -o pipefail
    sudo /run/current-system/sw/bin/tailscale debug prefs |
      jq -e "type == \"object\" and .RunSSH != true" >/dev/null
  '
  skip "OpenSSH login from a tailnet peer and recovery from Stopped" "The lab is logged out of Tailscale"
  check "tailscale-prefs exits successfully while logged out" '
    set -o pipefail
    for attempt in $(seq 1 15); do
      if sudo launchctl print system/com.dotfiles.tailscale-prefs |
        grep -E "^[[:space:]]*last exit code = 0$" >/dev/null; then
        exit 0
      fi
      sleep 1
    done
    exit 1
  '
fi

check_user "t3 reports the configured nightly version" "
  pin=\$(nix eval --raw \"path:\$HOME/.dotfiles/nix#darwinConfigurations.$HOST.config.home-manager.users.$HOST_USER.launchd.agents.t3-install.config.ProgramArguments\" \
    --apply 'args: builtins.elemAt args 1') || exit 1
  for attempt in \$(seq 1 90); do
    if [ \"\$(\"\$HOME/.local/bin/t3\" --version 2>/dev/null)\" = \"t3 v\$pin\" ]; then
      exit 0
    fi
    sleep 2
  done
  exit 1
"
check_user "T3's GUI service is running and serving its loopback environment" '
  set -o pipefail
  plist="$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist"
  job="gui/$(id -u)/com.t3tools.t3code.service"
  runtime="$HOME/.t3/userdata/server-runtime.json"
  for attempt in $(seq 1 30); do
    if test -f "$plist" &&
      launchctl print "$job" 2>/dev/null | grep -E "^[[:space:]]*state = running$" >/dev/null &&
      origin=$(jq -er "select(.serviceManaged == true) | .origin | strings
        | select(test(\"^http://(127[.]0[.]0[.]1|localhost|\\\\[::1\\\\]):[0-9]+$\"))" "$runtime" 2>/dev/null) &&
      /usr/bin/curl --fail --silent --noproxy "*" --max-time 5 "$origin/.well-known/t3/environment" |
        jq -e ".environmentId | strings | length > 0" >/dev/null; then
      exit 0
    fi
    sleep 2
  done
  exit 1
'
check "T3's Serve agent is loaded in the GUI session" \
  'launchctl print "gui/$(id -u)/com.dotfiles.t3-tailscale-serve" >/dev/null'
check_user "T3's Serve agent reconciles at login and every 30 seconds" '
  plist="$HOME/Library/LaunchAgents/com.dotfiles.t3-tailscale-serve.plist"
  test "$(plutil -extract RunAtLoad raw -expect bool -o - "$plist")" = true &&
    test "$(plutil -extract StartInterval raw -expect integer -o - "$plist")" = 30 &&
    ! plutil -extract KeepAlive raw -o - "$plist" >/dev/null 2>&1
'
if [[ "$HOST" == lab-mini ]]; then
  check_user "T3's Serve agent exits successfully while Tailscale is logged out" '
    job="gui/$(id -u)/com.dotfiles.t3-tailscale-serve"
    launchctl print "$job" | grep -Eq "^[[:space:]]*last exit code = 0$"
  '
  skip "T3 HTTPS mapping and pairing" "The lab is logged out of Tailscale"
fi
check "T3's service uses stable profile paths" "
  service_path=\$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:PATH' \
    \"\$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist\") || exit 1
  expected=\"/etc/profiles/per-user/$HOST_USER/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin:\$HOME/.local/bin\"
  case \":\$service_path:\" in
    *:/nix/store/*) exit 1 ;;
  esac
  case \"\$service_path\" in
    \"\$expected\"|\"\$expected\":*) exit 0 ;;
    *) exit 1 ;;
  esac
"
check_user "agent-browser is installed" 'agent-browser --version'
check_user "agent-browser has an executable Chrome in its browser cache" '
  browsers="$HOME/.agent-browser/browsers"
  app="Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  for attempt in $(seq 1 90); do
    for browser in "$browsers"/chrome-*/"$app" "$browsers"/chrome-*/chrome-mac-*/"$app"; do
      test -x "$browser" && exit 0
    done
    sleep 2
  done
  exit 1
'
