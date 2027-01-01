# shellcheck shell=bash disable=SC2016
[[ "$ROLE" == workstation ]] || return 0

check_user "workstation tools resolve to Nix on the login PATH" '
  for tool in age agy dockutil gpg python3.12 revolver sops nvim; do
    path=$(command -v "$tool") && resolved=$(realpath "$path") || exit 1
    case "$resolved" in
      /nix/store/*) ;;
      *) exit 1 ;;
    esac
  done
'

check_user "apps from Nix are copied to /Applications/Nix Apps and pass the signature check" '
  for app in Freelens KeepingYouAwake "Podman Desktop"; do
    path="/Applications/Nix Apps/$app.app"
    test -d "$path" && test ! -L "$path" && codesign --verify --deep "$path" || exit 1
  done
'

check_user "gcloud, its GKE plugin, gws and mise come from Nix" '
  for tool in gcloud gke-gcloud-auth-plugin gws mise; do
    case "$(realpath "$(command -v "$tool")")" in /nix/store/*) ;; *) exit 1 ;; esac
  done
  gcloud --version && gke-gcloud-auth-plugin --version && gws --version && mise --version
'

# A fresh login, as launchd services (T3) get it: an SSH session has already run nix-darwin's
# set-environment, so a nested `sh -l` only reorders that PATH through path_helper.
check_fresh_login() {
  check "$1" "env -i HOME=\"\$HOME\" USER=\"\$USER\" LOGNAME=\"\$USER\" /bin/sh -lc $(printf '%q' "$2")"
}

check_fresh_login "Homebrew is on the login PATH after Nix and before Apple's directories" '
  case ":$PATH:" in
    *:/run/current-system/sw/bin:*:/opt/homebrew/bin:/opt/homebrew/sbin:*:/usr/bin:*) ;;
    *) exit 1 ;;
  esac
'

check_fresh_login "nix-homebrew owns the brew launcher and prefix" '
  test "$(command -v brew)" = /run/current-system/sw/bin/brew &&
    test -f /opt/homebrew/.managed_by_nix_darwin &&
    test "$(brew --prefix)" = /opt/homebrew
'

# Zim's homebrew module puts Homebrew first again; the local nix-homebrew module right after it
# (zsh/.config/zim/.zimrc) must undo that before later modules resolve their tools at startup.
# The init.zsh checked is the one zimfw generated in the VM for an interactive start.
check_user "Zim loads the nix-homebrew module right after homebrew, before the modules that resolve tools" '
  TERM=xterm-256color script -q /dev/null zsh -lic exit >/dev/null 2>&1
  init="$HOME/.config/zim/init.zsh"
  hb=$(grep -n "modules/homebrew/init.zsh" "$init" | head -n 1 | cut -d: -f1)
  nh=$(grep -n "zim-modules/nix-homebrew/init.zsh" "$init" | head -n 1 | cut -d: -f1)
  st=$(grep -n "modules/zim-starship/init.zsh" "$init" | head -n 1 | cut -d: -f1)
  test -n "$hb" && test -n "$nh" && test -n "$st" && test "$nh" -eq $((hb + 3)) && test "$nh" -lt "$st" &&
    sed -n "$((nh - 1))p" "$init" | grep -qx "if _nix_homebrew; then"
'
check_user "zim-starship calls Nix's starship, not Homebrew's" '
  cache="$HOME/.config/zim/modules/zim-starship/starship-init.zsh"
  test -r "$cache" && ! grep -q "/opt/homebrew/bin/starship" "$cache"
'

if [[ "$HOST" == lab-workstation ]]; then
  check_user "Homebrew installed Stats" '
    brew list --cask stats >/dev/null &&
      test -d /Applications/Stats.app
  '

  check "the active Homebrew manifest has no App Store installs" '
    brewfile=$(grep -Eo "/nix/store/[a-z0-9]+-Brewfile" /run/current-system/activate | sort -u)
    test -r "$brewfile" &&
      grep -q "^cask \"stats\"" "$brewfile" &&
      ! grep -Eq "^[[:space:]]*mas[[:space:]]" "$brewfile"
  '
fi
