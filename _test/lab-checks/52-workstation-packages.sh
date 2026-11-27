# shellcheck shell=bash disable=SC2016
[[ "$ROLE" == workstation ]] || return 0

check_user "workstation tools resolve to Nix on the login PATH" '
  for tool in age dockutil gpg python3.12 revolver sops nvim; do
    path=$(command -v "$tool") && resolved=$(realpath "$path") || exit 1
    case "$resolved" in
      /nix/store/*) ;;
      *) exit 1 ;;
    esac
  done
'

check_user "nix-homebrew owns the brew launcher and prefix" '
  test "$(command -v brew)" = /run/current-system/sw/bin/brew &&
    test -f /opt/homebrew/.managed_by_nix_darwin &&
    test "$(brew --prefix)" = /opt/homebrew
'

if [[ "$HOST" == lab-workstation ]]; then
  check_user "Homebrew installed KeepingYouAwake" '
    brew list --cask keepingyouawake >/dev/null &&
      test -d /Applications/KeepingYouAwake.app
  '

  check "the active Homebrew manifest has no App Store installs" '
    brewfile=$(grep -Eo "/nix/store/[a-z0-9]+-Brewfile" /run/current-system/activate | sort -u)
    test -r "$brewfile" &&
      grep -q "^cask \"keepingyouawake\"" "$brewfile" &&
      ! grep -Eq "^[[:space:]]*mas[[:space:]]" "$brewfile"
  '
fi
