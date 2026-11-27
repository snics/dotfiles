# shellcheck shell=bash
# Server access and AI tools. Sourced by _test/nix-lab.sh verify.
# Commands passed to check expand in the guest shell.
# shellcheck disable=SC2016
check "tailscaled is running in the system launchd domain" \
  "sudo launchctl print system/com.tailscale.tailscaled | grep -Eq '^[[:space:]]*state = running$'"
check "tailscaled has KeepAlive enabled" \
  'test "$(/usr/libexec/PlistBuddy -c "Print :KeepAlive" /Library/LaunchDaemons/com.tailscale.tailscaled.plist)" = true'
check_user "tailscale matches the fleet package version" "
  expected=\$(nix eval --raw \"path:\$HOME/.dotfiles/nix#darwinConfigurations.$HOST.config.services.tailscale.package.version\") &&
  test \"\$(tailscale version | sed -n '1p')\" = \"\$expected\"
"

if [[ "$HOST" == lab-mini ]]; then
  check "tailscaled waits for interactive login on the unregistered lab host" \
    "sudo /run/current-system/sw/bin/tailscale status --json --peers=false | grep -Eq '\"BackendState\":[[:space:]]*\"NeedsLogin\"'"
  check_user "tailscale-ready reports the logged-out state" \
    'command -v tailscale-ready && ! tailscale-ready'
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
check "T3's own background service is loaded in the GUI session" '
  for attempt in $(seq 1 30); do
    if test -f "$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist" &&
      launchctl print "gui/$(id -u)/com.t3tools.t3code.service" >/dev/null 2>&1; then
      exit 0
    fi
    sleep 2
  done
  exit 1
'
check "T3's service PATH includes the Nix user profile" "
  service_path=\$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:PATH' \
    \"\$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist\") || exit 1
  case \":\$service_path:\" in
    *':/etc/profiles/per-user/$HOST_USER/bin:'*) exit 0 ;;
    *) exit 1 ;;
  esac
"
check_user "clauth is installed" 'clauth --version'
check "clauth LaunchAgent is loaded in the GUI session" \
  'launchctl print "gui/$(id -u)/com.dotfiles.clauth-daemon"'
check_user "agent-browser is installed" 'agent-browser --version'
