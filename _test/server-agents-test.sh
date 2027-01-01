#!/usr/bin/env bash
# Offline tests for the server agent scripts on macOS. Requires GNU coreutils
# and jq. Uses disposable homes and local command stubs.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
testDir="$(mktemp -d "${TMPDIR:-/tmp}/server-agents-test.XXXXXX")"
trap 'rm -rf "$testDir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { [[ "$1" == "$2" ]] || fail "$3 (expected $1, got $2)"; }
write_stub() {
  { printf '%s\n' '#!/bin/bash' 'set -euo pipefail'; cat; } >"$1"
  chmod +x "$1"
}

coreutilsDir="$testDir/coreutils"
mkdir "$coreutilsDir"
for utility in mv date sha256sum stat touch; do
  utilityPath="$(command -v "g$utility" || command -v "$utility")"
  ln -s "$utilityPath" "$coreutilsDir/$utility"
done
testPath="$coreutilsDir:$PATH"

test_recovery() (
  calls="$testDir/launchctl-calls"
  responses=()
  # The sourced recovery snippet calls these fakes by their absolute names.
  # shellcheck disable=SC2329
  /bin/sleep() { :; }
  # shellcheck disable=SC2329
  /bin/launchctl() {
    printf '%s\n' "$*" >>"$calls"
    case "$*" in
      'print system/com.tailscale.tailscaled')
        attempt="$(wc -l <"$calls")"
        state="${responses[attempt - 1]:-unloaded}"
        [[ "$state" != unloaded ]] || return 1
        printf 'system/com.tailscale.tailscaled = {\n\tstate = %s\n}\n' "$state"
        ;;
      'bootstrap system /Library/LaunchDaemons/com.tailscale.tailscaled.plist')
        return "$bootstrapCode"
        ;;
      *) fail "unexpected launchctl call $*" ;;
    esac
  }
  run_recovery() {
    : >"$calls"
    # shellcheck source=/dev/null
    source "$repo/nix/modules/darwin/server/tailscale-recover.sh"
  }

  bootstrapCode=0
  responses=(running)
  run_recovery
  expect 'print system/com.tailscale.tailscaled' "$(<"$calls")" 'running job is left alone'

  responses=(unloaded running)
  run_recovery
  expect 0 "$(awk '/^bootstrap / { n++ } END { print n+0 }' "$calls")" 'job that returns during retry'

  responses=(stopping unloaded unloaded unloaded)
  run_recovery
  expect 5 "$(wc -l <"$calls" | tr -d ' ')" 'checks while the job is shutting down'
  expect 'bootstrap system /Library/LaunchDaemons/com.tailscale.tailscaled.plist' \
    "$(tail -n 1 "$calls")" 'bootstraps an unloaded job'

  bootstrapCode=1
  run_recovery 2>"$testDir/recovery-error"
  grep -q 'Could not bootstrap tailscaled' "$testDir/recovery-error" ||
    fail 'bootstrap failure is logged without failing activation'

  responses=(unloaded unloaded unloaded unloaded unloaded running)
  run_recovery 2>"$testDir/recovery-error"
  [[ ! -s "$testDir/recovery-error" ]] || fail 'concurrent bootstrap reports a spurious error'
)

setup_tailscale_prefs() {
  testHome="$testDir/tailscale $1"
  stubs="$testHome/bin"
  export TEST_TS_STATE=Running TEST_TS_SSH=true TEST_TS_LOG="$testHome/calls" TEST_NOW=1700000000
  mkdir -p "$stubs"
  : >"$TEST_TS_LOG"
  printf 'ssh-ed25519 test-host-key\n' >"$testHome/host-key"
  printf 'ssh-ed25519 test-fleet-key\n' >"$testHome/fleet-key"
  write_stub "$stubs/tailscale" <<'EOF'
case "$*" in
  'status --json --peers=false')
    printf '{"BackendState":"%s","TailscaleIPs":["100.64.0.12"]}\n' "$TEST_TS_STATE" ;;
  'debug prefs') printf '{"RunSSH":%s}\n' "$TEST_TS_SSH" ;;
  *)
    printf '%s\n' "$*" >>"$TEST_TS_LOG"
    case "$1" in
      set) ;;
      up) exit "${TEST_TS_UP_EXIT:-0}" ;;
      *) exit 99 ;;
    esac
    ;;
esac
EOF
  write_stub "$stubs/application-firewall" <<'EOF'
[[ "$*" == --getglobalstate ]]
printf 'Firewall state (State = %s)\n' "${TEST_APPLICATION_FIREWALL:-0}"
EOF
  write_stub "$stubs/pfctl" <<'EOF'
case "$*" in
  -si) printf 'Status: %s\n' "${TEST_PF_STATE:-Disabled}" ;;
  -sr | '-a * -sr') printf '%s\n' "${TEST_PF_RULE:-}" ;;
  -sn | '-a * -sn') printf '%s\n' "${TEST_PF_REDIRECT:-}" ;;
  *) exit 99 ;;
esac
EOF
  write_stub "$stubs/sshd" <<'EOF'
[[ "$*" == '-T -C user=admin,host=100.64.0.12,addr=100.64.0.12,laddr=100.64.0.12,lport=22' ]]
printf 'ListenAddress %s:22\n' "${TEST_LISTEN_ADDR:-0.0.0.0}"
printf 'AllowUsers %s\n' "${TEST_SSH_USER:-admin}"
printf '%s\n' 'permitrootlogin no' 'pubkeyauthentication yes' 'kbdinteractiveauthentication no'
printf 'passwordauthentication %s\n' "${TEST_PASSWORD_AUTH:-no}"
printf 'AuthorizedKeysCommand %s\n' "${TEST_KEY_COMMAND:-/bin/cat /etc/ssh/nix_authorized_keys.d/%u}"
if [[ -n "${TEST_DENY_USER:-}" ]]; then printf 'DenyUsers %s\n' "$TEST_DENY_USER"; fi
EOF
  write_stub "$stubs/ssh-keyscan" <<'EOF'
[[ "$*" == '-4 -T 4 -t ed25519 100.64.0.12' ]]
printf '100.64.0.12 ssh-ed25519 %s\n' "${TEST_SSH_HOST_KEY:-test-host-key}"
exit "${TEST_KEYSCAN_EXIT:-0}"
EOF
  write_stub "$stubs/timeout" <<'EOF'
while [[ "$1" == --* ]]; do shift; done
shift
exec "$@"
EOF
  write_stub "$stubs/date" <<'EOF'
[[ "$*" == +%s ]]
printf '%s\n' "$TEST_NOW"
EOF
}

run_reconcile() {
  PATH="$stubs:$testPath" server_name=lab-mini server_routes="" server_user=admin \
    fleet_keys="${TEST_FLEET_KEYS-$testHome/fleet-key}" authkey="$testHome/authkey" state_dir="$testHome/state" \
    application_firewall="$stubs/application-firewall" \
    pfctl="$stubs/pfctl" sshd="$stubs/sshd" ssh_keyscan="$stubs/ssh-keyscan" ssh_host_key="$testHome/host-key" \
    "$BASH" -euo pipefail "$repo/nix/modules/darwin/server/tailscale-reconcile.sh" 2>"$testHome/error"
}

test_tailscale_ssh() (
  setup_tailscale_prefs ssh
  managed='set --advertise-exit-node --advertise-routes= --hostname=lab-mini'
  run_reconcile
  expect "$managed"$'\nset --ssh=false' "$(<"$TEST_TS_LOG")" 'disable interception after seeing the OpenSSH key on the tailnet IP'

  : >"$TEST_TS_LOG"
  TEST_TS_SSH=false run_reconcile
  expect "$managed" "$(<"$TEST_TS_LOG")" 'ordinary SSH needs no further change'

  # Never disable interception when the route could hit a filter or the wrong SSH listener.
  check_deferred() {
    : >"$TEST_TS_LOG"
    "$@" || fail 'deferring the cutover should not fail reconciliation'
    expect "$managed" "$(<"$TEST_TS_LOG")" 'unsafe cutover leaves the SSH preference intact'
    grep -q 'Keeping Tailscale SSH enabled' "$testHome/error" || fail 'deferring the cutover gives a reason'
  }
  TEST_PF_STATE=Enabled TEST_PF_RULE='block drop in on utun4' check_deferred run_reconcile
  TEST_PF_STATE=Enabled TEST_PF_REDIRECT='rdr on utun4 inet proto tcp to any port 22' check_deferred run_reconcile
  TEST_APPLICATION_FIREWALL=1 check_deferred run_reconcile
  TEST_LISTEN_ADDR=192.168.1.12 check_deferred run_reconcile
  TEST_SSH_USER=other check_deferred run_reconcile
  TEST_DENY_USER="admin" check_deferred run_reconcile
  TEST_KEY_COMMAND="/bin/false" check_deferred run_reconcile
  TEST_SSH_HOST_KEY=other-key check_deferred run_reconcile
  TEST_KEYSCAN_EXIT=1 check_deferred run_reconcile
  TEST_FLEET_KEYS="$testHome/missing-key" check_deferred run_reconcile
  TEST_FLEET_KEYS="" check_deferred run_reconcile
  : >"$TEST_TS_LOG"
  TEST_FLEET_KEYS="" TEST_PASSWORD_AUTH=yes run_reconcile
  expect "$managed"$'\nset --ssh=false' "$(<"$TEST_TS_LOG")" 'unprovisioned fleet keys can use the existing password login'
)

test_tailscale_stopped() (
  setup_tailscale_prefs stopped
  TEST_TS_STATE=Stopped run_reconcile
  expect up "$(<"$TEST_TS_LOG")" 'resuming a stopped node uses flagless up to retain preferences'
)

test_tailscale_join() (
  setup_tailscale_prefs join
  export TEST_TS_STATE=NeedsLogin TEST_TS_UP_EXIT=1
  run_reconcile
  expect '' "$(<"$TEST_TS_LOG")" 'a host with no key waits for interactive login'
  printf 'test-key-1\n' >"$testHome/authkey"
  if run_reconcile; then fail 'the failed enrollment should reach launchd'; fi
  expect "up --timeout=20s --auth-key=file:$testHome/authkey --advertise-exit-node --advertise-routes= --hostname=lab-mini" \
    "$(<"$TEST_TS_LOG")" 'a new join advertises routes without enabling Tailscale SSH'
  TEST_NOW=$((TEST_NOW + 899))
  run_reconcile
  expect 1 "$(awk 'END {print NR}' "$TEST_TS_LOG")" 'the same failing key is not retried during backoff'
  TEST_NOW=$((TEST_NOW + 1))
  if run_reconcile; then fail 'enrollment should retry when backoff expires'; fi
  expect 2 "$(awk 'END {print NR}' "$TEST_TS_LOG")" 'enrollment retries after 15 minutes'
  printf 'test-key-2\n' >"$testHome/authkey"
  TEST_TS_UP_EXIT=0 run_reconcile
  expect 3 "$(awk 'END {print NR}' "$TEST_TS_LOG")" 'a replaced key is tried immediately'
)

test_t3() (
  testHome="$testDir/t3 user"
  export T3CODE_HOME="$testHome/.t3" T3CODE_INSTALL_BIN_DIR="$testHome/.local/bin"
  export TEST_PIN=0.1.0-nightly.20990101.1
  export TEST_SERVICE_PATH="/etc/profiles/per-user/test/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin:$T3CODE_INSTALL_BIN_DIR"
  export TEST_T3_CALLS="$testDir/t3-calls" TEST_WANTED_PLIST="$testDir/t3-wanted.plist"
  runtime="$T3CODE_HOME/runtime/versions/$TEST_PIN"
  plist="$testHome/Library/LaunchAgents/com.t3tools.t3code.service.plist"
  archive="$testDir/t3-test.tar.gz"
  release="$testDir/archive/release"
  mkdir -p "$release" "$(dirname "$plist")"

  cat >"$release/t3" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ "$PATH" == "$TEST_SERVICE_PATH" ]] || { echo 'wrong T3 process PATH' >&2; exit 3; }
plist="$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist"
case "$*" in
  --version) echo "t3 v$TEST_PIN" ;;
  install)
    echo 'install' >>"$TEST_T3_CALLS"
    mkdir -p "$T3CODE_INSTALL_BIN_DIR"
    ln -s "$0" "$T3CODE_INSTALL_BIN_DIR/t3"
    ;;
  'service install'|'service install --allow-downgrade')
    printf '%s\n' "$*" >>"$TEST_T3_CALLS"
    if [[ "$TEST_T3_RESULT" == fail ]]; then
      echo 'Service failed to install' >&2
      exit 1
    fi
    if [[ "$TEST_T3_RESULT" == newer && "$*" == 'service install' ]]; then
      echo "Refusing to replace t3@0.2.0 with older t3@$TEST_PIN. Run the command again with --allow-downgrade to continue." >&2
      exit 1
    fi
    # Mirror T3's status check that treats PATH drift alone as current.
    if [[ ! -f "$plist" ]] || grep -q '^<!-- Reconcile the T3 service PATH -->' "$plist"; then
      echo 'rewrite' >>"$TEST_T3_CALLS.writes"
      cp "$TEST_WANTED_PLIST" "$plist"
    fi
    ;;
  *) exit 2 ;;
esac
EOF
  chmod +x "$release/t3"
  tar -czf "$archive" -C "${release%/*}" release

  write_plist() {
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$1</string>
    <key>T3CODE_HOME</key>
    <string>$T3CODE_HOME</string>
  </dict>
</dict>
</plist>
EOF
  }
  wantedPath="$TEST_SERVICE_PATH:$runtime:/opt/homebrew/bin:/usr/local/bin"
  write_plist "$wantedPath" >"$TEST_WANTED_PLIST"
  run_t3() {
    HOME="$testHome" PATH="/nix/store/fake-wrapper/bin:$testPath" TEST_T3_RESULT="${1:-success}" "$BASH" -euo pipefail \
      "$repo/nix/features/t3-server/install.sh" "$TEST_PIN" "$TEST_SERVICE_PATH" "$archive"
  }
  read_path() { /usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:PATH' "$plist"; }

  run_t3 || fail 'offline T3 installation'
  expect "$TEST_PIN" "$(<"$runtime/.install-complete")" 'archive installs the pinned runtime'
  expect "$wantedPath" "$(read_path)" 'fresh service PATH'
  expect $'install\nservice install' "$(<"$TEST_T3_CALLS")" 'fresh install needs no downgrade'

  run_t3
  expect 'service install' "$(tail -n 1 "$TEST_T3_CALLS")" 'current service needs no downgrade'
  expect rewrite "$(<"$TEST_T3_CALLS.writes")" 'current service needs no plist rewrite'

  write_plist "/nix/store/collected/bin:$wantedPath" >"$plist"
  run_t3
  expect "$wantedPath" "$(read_path)" 'PATH-only drift is repaired at the same version'

  write_plist '/usr/bin:/bin' >"$plist"
  run_t3 newer
  expect $'service install\nservice install --allow-downgrade' \
    "$(tail -n 2 "$TEST_T3_CALLS")" 'a newer service triggers the downgrade flag'
  expect "$wantedPath" "$(read_path)" 'rollback service PATH'

  write_plist '/usr/bin:/bin' >"$plist"
  if run_t3 fail; then fail 'other T3 install errors must be visible'; fi
  expect 'service install' "$(tail -n 1 "$TEST_T3_CALLS")" 'other T3 errors never trigger a downgrade'
  expect '/usr/bin:/bin' "$(read_path)" 'repair marker leaves the plist readable'
  run_t3
  expect "$wantedPath" "$(read_path)" 'retry repairs PATH after an install failure'
)

test_t3_serve() (
  testHome="$testDir/t3 serve"
  stubs="$testDir/t3-serve-bin"
  runtime="$testHome/.t3/userdata/server-runtime.json"
  export TEST_TAILSCALE_STATUS="$testDir/tailscale-status.json"
  export TEST_SERVE_STATUS="$testDir/serve-status.json" TEST_SERVE_CALLS="$testDir/serve-calls"
  mkdir -p "$stubs" "$(dirname "$runtime")"
  : >"$TEST_SERVE_CALLS"

  write_stub "$stubs/tailscale" <<'EOF'
case "$*" in
  'status --json --peers=false') cat "$TEST_TAILSCALE_STATUS" ;;
  'serve status --json') cat "$TEST_SERVE_STATUS" ;;
  'serve --bg --https=443 http://127.0.0.1:'*)
    printf '%s\n' "$*" >>"$TEST_SERVE_CALLS"
    jq --arg origin "$4" '.TCP["443"].HTTPS = true
      | .Web["mini.example.ts.net:443"].Handlers["/"].Proxy = $origin' "$TEST_SERVE_STATUS" >"$TEST_SERVE_STATUS.tmp"
    mv "$TEST_SERVE_STATUS.tmp" "$TEST_SERVE_STATUS"
    ;;
  *) echo "unexpected tailscale call: $*" >&2; exit 99 ;;
esac
EOF
  write_stub "$stubs/curl" <<'EOF'
[[ "${!#}" == http://127.0.0.1:*/.well-known/t3/environment ]]
[[ "${TEST_T3_PROBE:-ready}" == ready ]] || exit 7
printf '%s\n' '{"environmentId":"fixture"}'
EOF
  run_serve() {
    HOME="$testHome" PATH="$stubs:$testPath" TEST_T3_PROBE="${1:-ready}" "$BASH" -euo pipefail \
      "$repo/nix/features/t3-server/serve.sh"
  }
  write_runtime() {
    jq -n --arg origin "http://127.0.0.1:$1" --argjson managed "$2" \
      '{serviceManaged:$managed, origin:$origin}' >"$runtime"
  }

  write_runtime 4010 true
  printf '%s\n' '{"BackendState":"NeedsLogin"}' >"$TEST_TAILSCALE_STATUS"
  run_serve
  printf '%s\n' '{"BackendState":"Running","Self":{"DNSName":"mini.example.ts.net.","CapMap":{}}}' >"$TEST_TAILSCALE_STATUS"
  run_serve
  expect '' "$(<"$TEST_SERVE_CALLS")" 'Serve needs Tailscale login and HTTPS capability'

  printf '%s\n' '{"BackendState":"Running","Self":{"DNSName":"mini.example.ts.net.","CapMap":{"https":[]}}}' >"$TEST_TAILSCALE_STATUS"
  printf '%s\n' null >"$TEST_SERVE_STATUS"
  write_runtime 4010 false
  run_serve
  write_runtime 4010 true
  run_serve unavailable
  expect '' "$(<"$TEST_SERVE_CALLS")" 'Serve waits for a healthy managed T3 origin'

  run_serve
  expect 'serve --bg --https=443 http://127.0.0.1:4010' "$(<"$TEST_SERVE_CALLS")" 'creates a persistent HTTPS mapping'
  run_serve
  expect 'serve --bg --https=443 http://127.0.0.1:4010' "$(<"$TEST_SERVE_CALLS")" 'the same target needs no update'

  nod_route='.Web["mini.example.ts.net:8443"].Handlers["/"].Proxy'
  jq "$nod_route = \"http://127.0.0.1:4310\" | .TCP[\"8443\"].HTTPS = true" "$TEST_SERVE_STATUS" >"$TEST_SERVE_STATUS.tmp"
  mv "$TEST_SERVE_STATUS.tmp" "$TEST_SERVE_STATUS"
  write_runtime 4011 true
  run_serve
  run_serve
  expect $'serve --bg --https=443 http://127.0.0.1:4010\nserve --bg --https=443 http://127.0.0.1:4011' \
    "$(<"$TEST_SERVE_CALLS")" 'updates the persistent mapping once after T3 changes ports'
  expect 'http://127.0.0.1:4310' "$(jq -er "$nod_route" "$TEST_SERVE_STATUS")" 'Nod keeps its own HTTPS route'

  printf '%s\n' 'not JSON' >"$TEST_SERVE_STATUS"
  if run_serve; then fail 'unreadable Serve status must fail'; fi
  expect 2 "$(awk 'END {print NR}' "$TEST_SERVE_CALLS")" 'unreadable Serve status cannot trigger a rewrite'
)

setup_nod() {
  testHome="$testDir/nod $1"
  stubs="$testHome/stubs"
  nod="$testHome/.local/share/nod"
  compose="$nod/src/deployment/self-host"
  tag='nod-v0.10.1'
  revision=d40b2663ae28066f51baaecb4fff90b883c70bff
  label=org.nix-community.home.colima-default
  mkdir -p "$stubs" "$compose" "$nod/env"
  printf '# Stub secrets\n' >"$nod/env/.env"
  ln -s "$nod/env/.env" "$compose/.env"
  touch "$compose/compose.yaml"
  printf '%s\n' "$revision" >"$compose/source-revision"
  printf '%s\n' "$tag" >"$nod/source-version"
  printf '%s\n' "$tag" >"$nod/build-version"

  write_stub "$stubs/flock" <<'EOF'
case "$*" in
  '-E 75 -n 9') ;;
  '-E 75 -w 600 9') exit "${TEST_BACKUP_LOCK_EXIT:-0}" ;;
  *) exit 99 ;;
esac
EOF
  write_stub "$stubs/timeout" <<'EOF'
while [[ "$1" == --* ]]; do shift; done
if [[ -n "${TEST_TIMEOUTS:-}" ]]; then printf '%s\n' "$*" >>"$TEST_TIMEOUTS"; fi
# Simulate the whole bounded Docker wait without sleeping or touching the host.
[[ "$1 $2" != '594s bash' ]] || exit 124
shift
exec "$@"
EOF
  export TEST_DATE="$coreutilsDir/date"
  write_stub "$stubs/date" <<'EOF'
case "$*" in
  '+%s') printf '%s\n' "$TEST_NOW" ;;
  '-u +%Y%m%dT%H%M%SZ') printf '%s\n' "$TEST_BACKUP_STAMP" ;;
  *) exec "$TEST_DATE" "$@" ;;
esac
EOF
}

test_nod_up() (
  setup_nod watchdog
  log="$testHome/nod-up.log"
  export TEST_NOW=1700000000 TEST_DOCKER_STATE=down TEST_COLIMA_STATE=down TEST_KICKSTART_EXIT=1
  export TEST_COLIMA_PID="$testHome/colima-pid" TEST_TIMEOUTS="$testHome/timeouts"
  export TEST_STOP_EXIT=124 TEST_FORCE_STOP_EXIT=1
  export TEST_UP_MODE=healthy TEST_PS="$testHome/ps.json" TEST_RESTARTED="$testHome/restarted"
  export TEST_DOCKER_CALLS="$testHome/docker-calls" TEST_LAUNCH_CALLS="$testHome/launchctl-calls"
  touch "$TEST_DOCKER_CALLS" "$TEST_LAUNCH_CALLS" "$TEST_PS" "$TEST_TIMEOUTS"
  printf '42\n' >"$TEST_COLIMA_PID"
  write_stub "$stubs/colima" <<'EOF'
[[ "$COLIMA_HOME" == "$HOME/.colima" ]]
case "$*" in
  'status default')
    case "$TEST_COLIMA_STATE" in
      up) exit 0 ;;
      down) echo 'colima is not running' >&2; exit 1 ;;
      timeout) exit 124 ;;
      kill-timeout) exit 137 ;;
      unknown) exit 125 ;;
      *) exit 99 ;;
    esac
    ;;
  'stop default')
    if [[ -n "${TEST_PID_AFTER_STOP:-}" ]]; then printf '%s\n' "$TEST_PID_AFTER_STOP" >"$TEST_COLIMA_PID"; fi
    exit "$TEST_STOP_EXIT"
    ;;
  *) exit 99 ;;
esac
EOF
  write_stub "$stubs/limactl" <<'EOF'
[[ "$*" == 'stop --force colima' && "$LIMA_HOME" == "$HOME/.colima/_lima" ]]
exit "$TEST_FORCE_STOP_EXIT"
EOF
  write_stub "$stubs/launchctl" <<'EOF'
case "$*" in
  "print gui/$UID/org.nix-community.home.colima-default")
    printf '    pid = %s\n' "$(<"$TEST_COLIMA_PID")" ;;
  "kickstart -k gui/$UID/org.nix-community.home.colima-default")
    printf '%s\n' "$*" >>"$TEST_LAUNCH_CALLS"
    exit "$TEST_KICKSTART_EXIT"
    ;;
  *) exit 99 ;;
esac
EOF
  write_stub "$stubs/docker" <<'EOF'
[[ "$DOCKER_HOST" == "unix://$HOME/.colima/default/docker.sock" ]]
case "$*" in
  info)
    if [[ -n "${TEST_PID_DURING_WAIT:-}" ]]; then printf '%s\n' "$TEST_PID_DURING_WAIT" >"$TEST_COLIMA_PID"; fi
    [[ "$TEST_DOCKER_STATE" == up ]]
    ;;
  'image inspect nod-server:local') ;;
  'image prune -f'|'builder prune -f --filter until=168h') ;;
  'compose --file compose.yaml --env-file .env --env-file '*)
    shift 7
    printf '%s\n' "$*" >>"$TEST_DOCKER_CALLS"
    case "$*" in
      'config --no-env-resolution --format json')
        printf '%s\n' '{"services":{"server":{"build":{},"image":"nod-server:local"}}}'
        ;;
      'up -d --no-build --wait --wait-timeout 600')
        [[ "$TEST_UP_MODE" == healthy || ( "$TEST_UP_MODE" == recover && -f "$TEST_RESTARTED" ) ]]
        ;;
      'ps --format json --orphans=false') cat "$TEST_PS" ;;
      'restart --no-deps -- browser server') touch "$TEST_RESTARTED" ;;
      *) echo "unexpected Compose call: $*" >&2; exit 99 ;;
    esac
    ;;
  *) echo "unexpected Docker call: $*" >&2; exit 99 ;;
esac
EOF
  write_stub "$stubs/tailscale" <<'EOF'
[[ "$*" == 'status --json' ]]
printf '%s\n' '{"BackendState":"NeedsLogin"}'
EOF
  write_stub "$stubs/curl" <<'EOF'
[[ "${!#}" == http://127.0.0.1:4310/ ]]
EOF

  run_up() {
    HOME="$testHome" PATH="$stubs:$testPath" "$BASH" "$repo/nix/features/nod/nod-up.sh" \
      "$testHome/pinned" "$tag" "$revision" "$label" >"$log" 2>&1
  }
  expect_up_failure() { if run_up; then fail "$1"; fi; }

  expect_up_failure 'Docker down on the first run'
  [[ -f "$nod/colima-status-failed" ]] || fail 'records the first unhealthy Colima status'
  TEST_COLIMA_STATE=up expect_up_failure 'Docker still unavailable with Colima running'
  [[ ! -f "$nod/colima-status-failed" ]] || fail 'running Colima clears the failure streak'
  expect_up_failure 'one failed Colima status after a running status must stand alone'
  TEST_COLIMA_STATE=unknown expect_up_failure 'unexpected failure in Colima status'
  [[ ! -f "$nod/colima-status-failed" ]] || fail 'an inconclusive Colima status clears the failure streak'
  TEST_COLIMA_STATE="timeout" expect_up_failure 'Colima status timeout with Docker down'
  [[ -f "$nod/colima-status-failed" ]] || fail 'a timed-out Colima status counts as a failure'
  expect 42 "$(<"$nod/colima-status-failed")" 'a timed-out Colima status counts as a failure'
  TEST_PID_DURING_WAIT=84 TEST_COLIMA_STATE="timeout" expect_up_failure 'Colima restarted during the Docker wait'
  [[ ! -f "$nod/colima-status-failed" ]] || fail 'a new process gets a fresh Docker startup wait'
  TEST_COLIMA_STATE="timeout" expect_up_failure 'first timeout for the new process'
  printf '85\n' >"$TEST_COLIMA_PID"
  TEST_COLIMA_STATE="timeout" expect_up_failure 'first timeout for another replacement process'
  expect '' "$(<"$TEST_LAUNCH_CALLS")" 'failures across different VM starts do not trigger recovery'

  TEST_COLIMA_STATE=kill-timeout expect_up_failure 'a second timeout should trigger forced recovery'
  expect "kickstart -k gui/$UID/$label" "$(<"$TEST_LAUNCH_CALLS")" 'Colima restarts after two VM status timeouts'
  expect $'30s colima stop default\n30s limactl stop --force colima' \
    "$(grep -E ' (colima|limactl) stop ' "$TEST_TIMEOUTS")" 'graceful and forced stops are both bounded'
  grep -q 'could not force Colima to stop' "$log" || fail 'forced-stop failure is logged before kickstart'
  expect "$TEST_NOW" "$(<"$nod/last-colima-restart")" 'a failed kickstart still sets the recovery cooldown'
  grep -q 'could not kickstart' "$log" || fail 'kickstart failure is logged'
  expect_up_failure 'first unhealthy status after the kickstart'
  TEST_NOW=$((TEST_NOW + 1799))
  expect_up_failure 'repeated failure within 30 minutes'
  expect 1 "$(awk 'END {print NR}' "$TEST_LAUNCH_CALLS")" 'Colima restart is rate limited'
  TEST_NOW=$((TEST_NOW + 1)) TEST_KICKSTART_EXIT=0
  TEST_STOP_EXIT=0 expect_up_failure 'watchdog leaves Docker reprobe to the next run'
  expect 2 "$(awk 'END {print NR}' "$TEST_LAUNCH_CALLS")" 'Colima restart is allowed after 30 minutes'
  expect 1 "$(grep -c 'limactl stop --force' "$TEST_TIMEOUTS")" 'a graceful stop needs no forced stop'
  TEST_NOW=$((TEST_NOW + 1800))
  expect_up_failure 'first bad status after retry'
  TEST_STOP_EXIT=0 TEST_PID_AFTER_STOP=86 expect_up_failure 'launchd started a replacement during the stop'
  expect 2 "$(awk 'END {print NR}' "$TEST_LAUNCH_CALLS")" 'a fresh Colima process needs no kickstart'
  expect_up_failure 'record an unhealthy Colima status before Docker returns'
  TEST_DOCKER_STATE=up
  run_up || { cat "$log"; fail 'healthy Docker starts Nod'; }
  [[ ! -f "$nod/colima-status-failed" ]] || fail 'healthy Docker clears the failure streak'

  TEST_UP_MODE=fail
  printf '%s\n' '[{"Service":"server","State":"running","Health":"starting"}]' >"$TEST_PS"
  expect_up_failure 'failed Compose up with no unhealthy services'
  [[ ! -f "$nod/last-health-restart" ]] || fail 'skip recovery for services that are still starting'

  TEST_UP_MODE=recover
  cat >"$TEST_PS" <<'EOF'
{"Service":"server","State":"running","Health":"unhealthy"}
{"Service":"browser","State":"running","Health":"unhealthy"}
{"Service":"browser","State":"running","Health":"unhealthy"}
{"Service":"postgres","State":"running","Health":"healthy"}
{"Service":"workspace","State":"exited","Health":"unhealthy"}
EOF
  : >"$TEST_DOCKER_CALLS"
  run_up || { cat "$log"; fail 'restart and recheck the unhealthy Nod services'; }
  expect $'up -d --no-build --wait --wait-timeout 600\nps --format json --orphans=false\nrestart --no-deps -- browser server\nup -d --no-build --wait --wait-timeout 600' \
    "$(tail -n 4 "$TEST_DOCKER_CALLS")" 'only running unhealthy services are restarted before rechecking the stack'
  rm "$TEST_RESTARTED"
  TEST_NOW=$((TEST_NOW + 3599))
  expect_up_failure 'repeated Nod service failure within an hour'
  [[ ! -f "$TEST_RESTARTED" ]] || fail 'Nod service restart must be rate limited'
  TEST_NOW=$((TEST_NOW + 1))
  run_up || { cat "$log"; fail 'Nod health recovery may retry after one hour'; }
)

make_backup_fixture() {
  local destination=$1 archive
  mkdir -p "$destination"
  printf '%s\n' nod-self-host-backup-v1 >"$destination/complete"
  printf '%s\n' 'fixture env' >"$destination/.env"
  printf '%s\n' "$revision" >"$destination/source-commit"
  printf '%s\n' 'PGDMP fixture archive' >"$destination/postgres.dump"
  for archive in server-data workspace-data workspace-tools browser-data; do
    printf '%s\n' 'fixture archive' >"$destination/$archive.tar.gz"
  done
}

test_nod_backup() (
  setup_nod backup
  backup_root="$testHome/Backups/nod"
  log="$testHome/nod-backup.log"
  export TEST_BACKUP_STAMP=20240108T000000Z TEST_BACKUP_SPACE=ample TEST_BACKUP_MODE=complete
  export TEST_SNAPSHOT_FIXTURE="$testHome/snapshot"
  export TEST_BACKUP_CALLS="$testHome/backup-calls" TEST_DU_CALLS="$testHome/du-calls"
  touch "$TEST_BACKUP_CALLS" "$TEST_DU_CALLS"
  for day in 01 02 03 04 05 06 07; do
    backup="$backup_root/202401${day}T000000Z"
    make_backup_fixture "$backup"
  done
  make_backup_fixture "$TEST_SNAPSHOT_FIXTURE"
  mkdir -p "$backup_root/20990101T000000Z" "$backup_root/.pending.interrupted"
  ln -s "$backup_root/20240107T000000Z" "$backup_root/20990102T000000Z"

  write_stub "$stubs/docker" <<'EOF'
case "$*" in
  info) [[ "${TEST_BACKUP_DOCKER:-up}" == up ]] ;;
  'compose --file compose.yaml --env-file .env exec -T postgres pg_restore --file=/dev/null')
    [[ $(cat) == 'PGDMP fixture archive' ]]
    ;;
  'compose --file compose.yaml --env-file .env config --no-env-resolution --format json')
    printf '%s\n' '{"name":"nod"}' ;;
  'volume ls --quiet --filter label=com.docker.compose.project=nod')
    printf '%s\n' nod_postgres ;;
  *) exit 99 ;;
esac
EOF
  write_stub "$stubs/du" <<'EOF'
[[ "$1 $2" == '-sk --' ]]
printf '%s\n' "${3##*/}" >>"$TEST_DU_CALLS"
printf '100000\t%s\n' "$3"
EOF
  write_stub "$stubs/df" <<'EOF'
[[ "$1 $2 $3" == '-k --output=avail --' ]]
[[ "$4" == "$HOME/Backups/nod" ]]
available=140000
if [[ "$TEST_BACKUP_SPACE" == ample || ( "$TEST_BACKUP_SPACE" == low && ! -d "$4/20240103T000000Z" ) ]]; then
  available=300000
fi
printf 'Avail\n%6d\n' "$available"
EOF
  write_stub "$compose/backup.sh" <<'EOF'
if [ "$TEST_BACKUP_SPACE" = low ]; then
  test ! -e "$HOME/Backups/nod/20240102T000000Z"
  test ! -e "$HOME/Backups/nod/20240103T000000Z"
fi
printf '%s\n' "$TEST_BACKUP_STAMP" >>"$TEST_BACKUP_CALLS"
cp -R "$TEST_SNAPSHOT_FIXTURE" "$1"
case "$TEST_BACKUP_MODE" in
  complete) ;;
  partial) rm "$1/workspace-data.tar.gz" ;;
  empty) : >"$1/postgres.dump" ;;
  truncated) printf 'PGDMP partial\n' >"$1/postgres.dump" ;;
  *) exit 99 ;;
esac
EOF
  run_backup() {
    HOME="$testHome" PATH="$stubs:$testPath" "$BASH" "$repo/nix/features/nod/nod-backup.sh" >"$log" 2>&1
  }

  run_backup || { cat "$log"; fail 'Nod backup with ample free space'; }
  [[ -f "$backup_root/20240108T000000Z/complete" && ! -e "$backup_root/20240101T000000Z" &&
    -f "$backup_root/20240102T000000Z/complete" && ! -e "$backup_root/.pending.interrupted" ]] ||
    fail 'normal retention keeps seven snapshots and cleans interrupted staging'

  TEST_BACKUP_STAMP=20240109T000000Z TEST_BACKUP_SPACE=low
  run_backup || { cat "$log"; fail 'prune oldest snapshots before staging a backup'; }
  [[ -f "$backup_root/20240109T000000Z/complete" && -f "$backup_root/20240104T000000Z/complete" ]] ||
    fail 'low space pruning stops as soon as enough space is available'

  TEST_BACKUP_STAMP=20240110T000000Z TEST_BACKUP_SPACE=full
  if run_backup; then fail 'Nod backup must fail when two snapshots remain and space is still low'; fi
  grep -q 'insufficient space for Nod backup' "$log" || fail 'low space failure is logged'
  [[ -f "$backup_root/20240108T000000Z/complete" && -f "$backup_root/20240109T000000Z/complete" &&
    ! -e "$backup_root/20240107T000000Z" ]] || fail 'retains the two newest complete snapshots'
  [[ -d "$backup_root/20990101T000000Z" && -L "$backup_root/20990102T000000Z" ]] ||
    fail 'pruning skips incomplete and symlinked snapshots'
  expect $'20240107T000000Z\n20240108T000000Z\n20240109T000000Z' "$(<"$TEST_DU_CALLS")" 'estimates space using the newest complete snapshot'
  expect $'20240108T000000Z\n20240109T000000Z' "$(<"$TEST_BACKUP_CALLS")" 'failed space check skips staging'
  expect failed "$(<"$nod/backup-last-result")" 'a failed space check is recorded for backup status'

  TEST_BACKUP_SPACE=ample
  for mode in partial empty truncated; do
    TEST_BACKUP_MODE=$mode
    if run_backup; then fail "the $mode backup must fail despite an upstream completion marker"; fi
    [[ ! -e "$backup_root/20240110T000000Z" ]] || fail "the $mode backup must not be published"
    expect failed "$(<"$nod/backup-last-result")" "the $mode backup is recorded as a failure"
  done
  grep -q 'could not read the completed PostgreSQL dump' "$log" || fail 'a truncated dump fails the full read'

  TEST_BACKUP_MODE=complete
  run_backup || { cat "$log"; fail 'a successful retry publishes the replacement backup'; }
  expect ok "$(<"$nod/backup-last-result")" 'a successful retry clears the previous failure'
  [[ -s "$backup_root/20240110T000000Z/dump-size" ]] || fail 'successful publication records the validated dump size'
  [[ ! -e "$nod/backup-running" ]] || fail 'the active-attempt marker is cleared after completion'
  if TEST_BACKUP_DOCKER=down run_backup; then fail 'Docker down must fail the nightly job'; fi
  expect failed "$(<"$nod/backup-last-result")" 'a failure before producing a dump is recorded'
  if TEST_BACKUP_LOCK_EXIT=75 run_backup; then fail 'a lock timeout must fail the nightly job'; fi
  expect failed "$(<"$nod/backup-last-result")" 'a lock timeout is recorded as a failed night'

  printf 'ok\n' >"$nod/backup-last-result"
  # shellcheck disable=SC2016 # code for the child shell
  if HOME="$testHome" PATH="$stubs:$testPath" TEST_BACKUP_MODE=empty TEST_BACKUP_STAMP=20240111T000000Z \
    "$BASH" -euo pipefail -c '
      source "$1/common.sh"
      source "$1/sync-source.sh"
      nod_require_secrets
      nod_begin -n
      nod_prepare_source "$2" nod-v0.11.4 "$3"
    ' _ "$repo/nix/features/nod" "$testHome/new-source" "$revision" >"$log" 2>&1; then
    fail 'an invalid pre-update backup must block the source sync'
  fi
  [[ ! -e "$nod/pending-source-version" ]] || fail 'source sync must wait for a usable pre-update backup'
  expect failed "$(<"$nod/backup-last-result")" 'a pre-update backup failure is visible in the same status'
)

test_nod_backup_status() (
  setup_nod status
  export TEST_NOW=1704672000
  log="$testHome/status"
  root="$testHome/Backups/nod"
  run_status() {
    HOME="$testHome" PATH="$stubs:$testPath" "$BASH" "$repo/nix/features/nod/nod-backup-status.sh" "$@" >"$log" 2>&1
  }
  status_failure() {
    if run_status --warn-only; then fail "$1"; fi
    grep -qF "$2" "$log" || { cat "$log"; fail "$1"; }
  }
  status_failure 'an existing installation with no backup warns immediately' 'No usable Nod backup'
  rm "$nod/build-version"
  "$coreutilsDir/touch" -d "@$TEST_NOW" "$nod/backup-watch-since"
  run_status --warn-only || fail 'fresh install can wait for its first backup'
  expect '' "$(<"$log")" 'fresh SSH login has no backup warning'
  TEST_NOW=$((TEST_NOW + 48 * 3600))
  run_status --warn-only || fail 'first backup is not overdue at exactly 48 hours'
  TEST_NOW=$((TEST_NOW + 1))
  status_failure 'the first backup is overdue after 48 hours' 'No usable Nod backup'

  TEST_NOW=1704672000
  make_backup_fixture "$root/20240105T000000Z"
  make_backup_fixture "$root/20240107T000000Z"
  : >"$root/20240107T000000Z/postgres.dump"
  make_backup_fixture "$root/20990101T000000Z"
  status_failure 'an empty or future backup cannot hide a stale one' '20240105T000000Z) is older than 48 hours'
  make_backup_fixture "$root/20240106T000000Z"
  run_status || fail 'a usable backup exactly 48 hours old is healthy'
  expect 'Newest usable Nod backup is 20240106T000000Z.' "$(<"$log")" 'explicit status shows the latest usable backup'
  TEST_NOW=$((TEST_NOW + 1))
  status_failure 'the previous backup is stale one second after the deadline' 'older than 48 hours'

  latest="$root/20240108T000000Z"
  make_backup_fixture "$latest"
  "$coreutilsDir/stat" -c %s "$latest/postgres.dump" >"$latest/dump-size"
  printf 'failed\n' >"$nod/backup-last-result"
  status_failure 'a failed attempt is visible even with a fresh backup' 'The last Nod backup failed'
  printf 'ok\n' >"$nod/backup-last-result"
  printf '%s\n' "$$" >"$nod/backup-running"
  run_status --warn-only || fail 'a live backup is not interrupted'
  expect '' "$(<"$log")" 'healthy SSH login prints nothing while a backup runs'
  printf '2147483647\n' >"$nod/backup-running"
  status_failure 'a killed backup leaves an operator-visible warning' 'A Nod backup was interrupted'
  rm "$nod/backup-running"
  printf 'PGDMP short\n' >"$latest/postgres.dump"
  status_failure 'a shortened dump is ignored even with a completion marker' '20240106T000000Z) is older than 48 hours'
)

test_browser() (
  testHome="$testDir/browser user"
  cache="$testHome/.agent-browser"
  marker="$cache/chrome-install-version"
  export TEST_CHROME="$cache/browsers/chrome-test/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  export TEST_BROWSER_CALLS="$testDir/browser-calls"
  browser="$testDir/agent-browser"
  cat >"$browser" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ "$*" == install ]]
echo "$*" >>"$TEST_BROWSER_CALLS"
[[ "$TEST_BROWSER_RESULT" != fail ]] || exit 1
if [[ "$TEST_BROWSER_RESULT" == success ]]; then
  mkdir -p "$(dirname "$TEST_CHROME")"
  touch "$TEST_CHROME"
  chmod +x "$TEST_CHROME"
fi
EOF
  chmod +x "$browser"
  mkdir -p "$(dirname "$TEST_CHROME")"
  cp "$browser" "$TEST_CHROME"

  run_browser() {
    HOME="$testHome" PATH="$testPath" TEST_BROWSER_RESULT="${2:-success}" "$BASH" -euo pipefail \
      "$repo/nix/features/ai-browser/install.sh" \
      "$browser" "$1" "$testHome/.local/share/agent-browser" '{"headed":false}'
  }
  run_browser 0.41.1
  expect 0.41.1 "$(<"$marker")" 'existing Chrome without a version marker is refreshed'
  run_browser 0.41.1
  expect install "$(<"$TEST_BROWSER_CALLS")" 'matching marker and cached Chrome skip install'

  if run_browser 0.42.0 fail; then fail 'browser install failure must be visible'; fi
  expect 0.41.1 "$(<"$marker")" 'failed upgrade keeps the previous marker'
  run_browser 0.42.0
  expect 0.42.0 "$(<"$marker")" 'version bump refreshes Chrome'

  rm "$TEST_CHROME"
  if run_browser 0.42.0 no-browser; then fail 'successful exit without Chrome must retry'; fi
  run_browser 0.42.0
  [[ -x "$TEST_CHROME" ]] || fail 'matching marker with missing Chrome must reinstall'
)


test_recovery
echo 'PASS: tailscaled recovery'
test_tailscale_ssh
echo 'PASS: OpenSSH cutover on the tailnet'
test_tailscale_stopped
echo 'PASS: Tailscale resumes without changing preferences'
test_tailscale_join
echo 'PASS: headless enrollment without Tailscale SSH and with retry backoff'
test_t3
echo 'PASS: T3 archive, service PATH and rollback'
test_t3_serve
echo 'PASS: T3 persistent Tailscale Serve reconciliation'
test_nod_up
echo 'PASS: Colima and Nod watchdog recovery'
test_nod_backup
echo 'PASS: Nod backup validation, failures and retention'
test_nod_backup_status
echo 'PASS: Nod backup status, freshness and SSH warnings'
test_browser
echo 'PASS: agent-browser Chrome version marker'
