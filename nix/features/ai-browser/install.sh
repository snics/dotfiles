# shellcheck shell=bash
agentBrowser="$1"
version="$2"
profileDir="$3"
browserConfig="$4"

umask 077
cacheDir="$HOME/.agent-browser"
mkdir -p "$HOME/Library/Logs" "$profileDir" "$cacheDir"
exec >>"$HOME/Library/Logs/agent-browser-install.log" 2>&1

# Keep the user-level config writable for agent-browser's config commands.
config="$cacheDir/config.json"
if [[ ! -e "$config" && ! -L "$config" ]]; then
  (set -C; printf '%s\n' "$browserConfig" >"$config") || [[ -e "$config" ]]
fi

chrome_installed() {
  local app="Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing" browser
  for browser in "$cacheDir"/browsers/chrome-*/{,chrome-mac-*/}"$app"; do
    [[ -x "$browser" ]] && return 0
  done
  return 1
}

marker="$cacheDir/chrome-install-version"
if [[ -f "$marker" && "$(<"$marker")" == "$version" ]] && chrome_installed; then
  exit 0
fi

timeout --kill-after=10s 10m "$agentBrowser" install
if ! chrome_installed; then
  echo 'agent-browser install finished without a Chrome executable in its cache.' >&2
  exit 1
fi

staging="$(mktemp "$marker.XXXXXX")"
trap 'rm -f "$staging"' EXIT
printf '%s\n' "$version" >"$staging"
mv -fT "$staging" "$marker"
