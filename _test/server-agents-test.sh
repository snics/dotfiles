#!/usr/bin/env bash
# Offline tests for the server agent scripts on macOS. Requires GNU coreutils
# (on Homebrew, timeout and gmv) and uses disposable homes and a fake T3 archive.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
testDir="$(mktemp -d "${TMPDIR:-/tmp}/server-agents-test.XXXXXX")"
trap 'rm -rf "$testDir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { [[ "$1" == "$2" ]] || fail "$3 (expected $1, got $2)"; }

coreutilsDir="$testDir/coreutils"
mkdir "$coreutilsDir"
mvExe="$(command -v gmv || command -v mv)"
ln -s "$mvExe" "$coreutilsDir/mv"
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

test_clauth() (
  testHome="$testDir/clauth"
  plist="$testHome/Library/LaunchAgents/com.dotfiles.clauth-daemon.plist"
  mkdir -p "$(dirname "$plist")"
  # Even if the ownership check regresses, the script cannot call real launchctl.
  # shellcheck disable=SC2329
  launchctl() { echo "clauth attempted launchctl $*" >&2; exit 98; }
  export -f launchctl
  check_protected() {
    for action in '' --remove; do
      out="$(HOME="$testHome" "$BASH" "$repo/_install/clauth-daemon.sh" "$action")"
      [[ "$out" == *'Home Manager manages com.dotfiles.clauth-daemon'* ]] || fail 'clauth ownership message'
      [[ -e "$plist" || -L "$plist" ]] || fail 'clauth removed a protected plist'
    done
  }
  ln -s /nix/store/example-home-manager-files/Library/LaunchAgents/com.dotfiles.clauth-daemon.plist "$plist"
  check_protected
  rm "$plist"
  touch "$plist"
  chmod 444 "$plist"
  check_protected
)

test_recovery
echo 'PASS: tailscaled recovery'
test_t3
echo 'PASS: T3 archive, service PATH and rollback'
test_browser
echo 'PASS: agent-browser Chrome version marker'
test_clauth
echo 'PASS: Home Manager clauth plist protection'
