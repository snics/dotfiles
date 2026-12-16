# shellcheck shell=bash
# Launched by Home Manager in the logged-in user's GUI session (features/rex.nix).
# Installs the pinned Rex.app from the verified DMG into ~/Applications and starts
# it hidden, so its bundled server hosts persistent sessions for remote clients.
version="$1"
build="$2"
dmg="$3"
app="$HOME/Applications/Rex.app"

umask 022
mkdir -p "$HOME/Library/Logs" "$HOME/Applications"
exec >>"$HOME/Library/Logs/rex-install.log" 2>&1

installed() {
  [[ "$(/usr/bin/defaults read "$app/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)" == "$version" &&
    "$(/usr/bin/defaults read "$app/Contents/Info.plist" CFBundleVersion 2>/dev/null)" == "$build" ]]
}

if ! installed; then
  echo "$(date '+%F %T') installing Rex $version ($build)"
  mnt="$(mktemp -d)"
  staging="$HOME/Applications/.Rex.app.staging"
  trap '/usr/bin/hdiutil detach "$mnt" -quiet 2>/dev/null; rm -rf "$mnt" "$staging"' EXIT
  /usr/bin/hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$dmg" >/dev/null
  rm -rf "$staging"
  /usr/bin/ditto "$mnt/Rex.app" "$staging"
  # A running app keeps its old binary mapped; quit it before the swap.
  /usr/bin/osascript -e 'quit app id "com.superlogical.rex"' 2>/dev/null || true
  rm -rf "$app"
  mv "$staging" "$app"
  installed || {
    echo 'The installed Rex.app does not report the pinned version.' >&2
    exit 1
  }
fi

# -g: don't bring it to the front; -j: launch hidden. The bundled server keeps
# running while the app is open, which is what remote Rex clients connect to.
/usr/bin/open -g -j "$app"
