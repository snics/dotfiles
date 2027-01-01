# shellcheck shell=bash
# The daemon's paths and preferences are set by tailscale.nix.
# shellcheck disable=SC2154

prefs=(--advertise-exit-node "--advertise-routes=$server_routes" "--hostname=$server_name")

firewall_allows_ssh_cutover() {
  local state rules
  state=$(timeout --kill-after=1s 3s "$application_firewall" --getglobalstate) &&
    [[ "$state" == *'State = 0'* ]] || return 1

  state=$(timeout --kill-after=1s 3s "$pfctl" -si 2>/dev/null) || return 1
  case "$state" in
    'Status: Disabled'*) return 0 ;;
    'Status: Enabled'*) ;;
    *) return 1 ;;
  esac

  # A connection to our own address cannot prove that PF allows incoming tailnet traffic.
  rules=$(timeout --kill-after=1s 3s "$pfctl" -sr 2>/dev/null &&
    timeout --kill-after=1s 3s "$pfctl" -a '*' -sr 2>/dev/null) || return 1
  if [[ "$rules" =~ (^|$'\n')[[:blank:]]*block[[:blank:]] ]]; then
    return 1
  fi
  rules=$(timeout --kill-after=1s 3s "$pfctl" -sn 2>/dev/null &&
    timeout --kill-after=1s 3s "$pfctl" -a '*' -sn 2>/dev/null) || return 1
  [[ ! "$rules" =~ (^|$'\n')[[:blank:]]*rdr[[:blank:]] ]]
}

openssh_ready() {
  local address=$1 key
  firewall_allows_ssh_cutover || return 1
  [[ -z "$fleet_keys" || -s "$fleet_keys" ]] || return 1
  # Verify the effective configuration and then check which SSH server owns port 22.
  if ! timeout --kill-after=1s 4s "$sshd" -T \
    -C "user=$server_user,host=$address,addr=$address,laddr=$address,lport=22" |
    awk -v user="$server_user" -v ip="$address" -v keys="$fleet_keys" '
      tolower($1) == "listenaddress" && ($2 == "0.0.0.0:22" || $2 == ip ":22") { listening = 1 }
      tolower($1) == "allowusers" && $2 == user && NF == 2 { allowed = 1 }
      tolower($1) ~ /^(denyusers|denygroups|allowgroups)$/ { restricted = 1 }
      tolower($1) == "permitrootlogin" && tolower($2) == "no" { root_disabled = 1 }
      tolower($1) == "pubkeyauthentication" && tolower($2) == "yes" { public_key = 1 }
      tolower($1) == "passwordauthentication" { password = tolower($2) }
      tolower($1) == "kbdinteractiveauthentication" { interactive = tolower($2) }
      tolower($1) == "authorizedkeyscommand" && $2 == "/bin/cat" &&
        ($3 == keys || $3 == "/etc/ssh/nix_authorized_keys.d/%u") { key_command = 1 }
      END {
        login = keys == "" ? password == "yes" : key_command && password == "no" && interactive == "no"
        exit !(allowed && !restricted && listening && root_disabled && public_key && login)
      }
    '; then
    return 1
  fi
  key=$(awk '$1 == "ssh-ed25519" && NF >= 2 { print $1, $2; exit }' "$ssh_host_key") &&
    [[ -n "$key" ]] || return 1
  timeout --kill-after=1s 6s "$ssh_keyscan" -4 -T 4 -t ed25519 "$address" 2>/dev/null |
    awk -v key="$key" '$2 " " $3 == key { found = 1 } END { exit !found }'
}

join_tailnet() {
  [[ -n "$authkey" && -s "$authkey" ]] || return 0
  local digest now previous_key="" attempted_at="" retry="$state_dir/auth-attempt"
  umask 077
  mkdir -p "$state_dir"
  digest=$(sha256sum <"$authkey")
  digest=${digest%% *}
  now=$(date +%s)
  if [[ -r "$retry" ]]; then
    read -r previous_key attempted_at <"$retry" || true
  fi
  if [[ "$digest" == "$previous_key" && "$attempted_at" =~ ^[0-9]{1,12}$ ]] &&
    ((now >= 10#$attempted_at && now - 10#$attempted_at < 900)); then
    return 0
  fi
  # Record the attempt first, including if this process or the CLI is interrupted.
  printf '%s %s\n' "$digest" "$now" >"$retry.tmp"
  mv -T -- "$retry.tmp" "$retry"
  exec timeout --kill-after=1s 30s tailscale up --timeout=20s --auth-key="file:$authkey" "${prefs[@]}"
}

status=$(timeout --kill-after=1s 5s tailscale status --json --peers=false 2>/dev/null) || exit 0
state=$(jq -er .BackendState <<<"$status") || exit 0
case "$state" in
  Running)
    timeout --kill-after=1s 15s tailscale set "${prefs[@]}"
    run_ssh=$(timeout --kill-after=1s 5s tailscale debug prefs | jq -er '
      if type == "object" then (.RunSSH == true | tostring) else error("invalid preferences") end
    ')
    if [[ "$run_ssh" == true ]]; then
      address=$(jq -r '.TailscaleIPs[]? | select(test("^[0-9.]+$"))' <<<"$status")
      address=${address%%$'\n'*}
      if [[ -n "$address" ]] && openssh_ready "$address"; then
        exec timeout --kill-after=1s 15s tailscale set --ssh=false
      fi
      echo 'Keeping Tailscale SSH enabled. Check Remote Login, the SSH host key and the firewall on the tailnet.' >&2
    fi
    ;;
  Stopped)
    # In 1.104.5, bare up resumes a previously logged-in node by setting only WantRunning.
    # Bound it externally. Even --timeout would opt out of this behavior.
    exec timeout --kill-after=1s 30s tailscale up
    ;;
  NeedsLogin) join_tailnet ;;
esac
