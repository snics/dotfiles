# shellcheck shell=bash
# Launched by Home Manager in the logged-in user's GUI session.
version="$1"
servicePath="$2"
archive="$3"
runtime="$T3CODE_HOME/runtime/versions/$version"
t3="$runtime/t3"

umask 077
mkdir -p "$HOME/Library/Logs"
exec >>"$HOME/Library/Logs/t3-install.log" 2>&1

# Stage the verified archive in T3's own runtime layout. The service and
# `t3 install` can then use it directly, including helpers beside the binary.
runtime_ready() {
  [[ -f "$runtime/.install-complete" && "$(<"$runtime/.install-complete")" == "$version" &&
    "$(PATH="$servicePath" "$t3" --version 2>/dev/null)" == "t3 v$version" ]]
}
if ! runtime_ready; then
  mkdir -p "${runtime%/*}"
  staging="$(mktemp -d "${runtime%/*}/.staging-XXXXXX")"
  trap 'rm -rf "$staging"' EXIT
  /usr/bin/tar -xzf "$archive" -C "$staging" --strip-components=1
  if [[ "$(PATH="$servicePath" "$staging/t3" --version)" != "t3 v$version" ]]; then
    echo 'The staged T3 CLI did not report the pinned version.' >&2
    exit 1
  fi
  printf '%s\n' "$version" >"$staging/.install-complete"
  if ! runtime_ready; then
    rm -rf "$runtime"
    mv -T "$staging" "$runtime" || runtime_ready
  fi
fi

if [[ "$(PATH="$servicePath" "$T3CODE_INSTALL_BIN_DIR/t3" --version 2>/dev/null)" != "t3 v$version" ]]; then
  PATH="$servicePath" "$t3" install
fi

plist="$HOME/Library/LaunchAgents/com.t3tools.t3code.service.plist"
# bootService.ts appends the executable's directory and legacy macOS bin paths.
canonicalRuntime="$(cd -P "$runtime" && pwd)"
macBinPaths="/opt/homebrew/bin:/usr/local/bin"
service_path_current() {
  local installedPath
  installedPath="$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:PATH' "$plist" 2>/dev/null)" || return 1
  [[ ":$installedPath:" != *:/nix/store/* ]] &&
    [[ "$installedPath" == "$servicePath" ||
      "$installedPath" == "$servicePath:$runtime:$macBinPaths" ||
      "$installedPath" == "$servicePath:$canonicalRuntime:$macBinPaths" ]]
}
if [[ -f "$plist" ]] && ! service_path_current; then
  installedHome="$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:T3CODE_HOME' "$plist" 2>/dev/null || true)"
  # T3 ignores PATH when deciding whether to rewrite the unit. An XML comment
  # makes that comparison detect drift while preserving a valid, loadable plist.
  marker='<!-- Reconcile the T3 service PATH -->'
  if [[ "$installedHome" -ef "$T3CODE_HOME" ]] && /usr/bin/grep -Fxq '</plist>' "$plist" &&
    ! /usr/bin/grep -Fxq "$marker" "$plist"; then
    printf '\n%s\n' "$marker" >>"$plist"
  fi
fi

# T3 owns service startup and repairs. Permit a rollback only when T3 refuses
# to replace a newer service version with the fleet's pin.
if result="$(PATH="$servicePath" "$t3" service install 2>&1)"; then
  printf '%s\n' "$result"
else
  code="$?"
  printf '%s\n' "$result" >&2
  if [[ "$result" != *'Refusing to replace t3@'*" with older t3@$version."* ]]; then
    exit "$code"
  fi
  PATH="$servicePath" "$t3" service install --allow-downgrade
fi

if ! service_path_current; then
  echo 'T3 service PATH did not match the fleet configuration.' >&2
  exit 1
fi
