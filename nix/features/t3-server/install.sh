# shellcheck shell=bash
# Launched by Home Manager in the logged-in user's GUI session.
version="$1"
t3="$T3CODE_INSTALL_BIN_DIR/t3"

mkdir -p "$HOME/Library/Logs"
exec >>"$HOME/Library/Logs/t3-install.log" 2>&1

if [[ "$("$t3" --version 2>/dev/null)" != "t3 v$version" ]]; then
  # The official installer honors the exact version over the nightly channel.
  # It verifies the release archive and reuses ~/.t3/runtime/versions/<version>.
  installer="$(mktemp)"
  trap 'rm -f "$installer"' EXIT
  /usr/bin/curl -fsSL --connect-timeout 10 --max-time 30 https://t3.codes/install.sh -o "$installer"
  T3CODE_CHANNEL=nightly T3CODE_VERSION="$version" \
    timeout --kill-after=10s 10m /bin/sh "$installer"
  [[ "$("$t3" --version)" == "t3 v$version" ]]
fi

# T3 owns its LaunchAgent, the active service version and the handoff on update.
# Allow reconciling to the pinned version when rolling back a Nix generation.
"$t3" service install --allow-downgrade
