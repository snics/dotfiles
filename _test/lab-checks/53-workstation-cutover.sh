# shellcheck shell=bash
# shellcheck disable=SC2016 # The commands are expanded by the remote login shell.
# Stow → Home Manager cutover on workstations (_install/stow-to-hm.sh, _docs/workstation-cutover.md).
# Sourced by `_test/nix-lab.sh verify`. Until the cutover Home Manager leaves the dotfile links to
# Stow; after it (`_test/nix-lab.sh stow-rehearsal`) Home Manager owns every one and Stow none.
[[ "$ROLE" == workstation ]] || return 0

# Home Manager must never write through a Stow link into the checkout — before or after.
check_not "no symlink inside the checkout points into the Nix store" \
  "find /Users/$HOST_USER/.dotfiles -type l -lname '/nix/store/*' | grep -q ."

# The dotfile guard (nix/modules/darwin/workstation/dotfiles-guard.nix) opens the activation.
check "the dotfile guard runs before nix-homebrew, Homebrew and Home Manager" '
  a=/run/current-system/activate
  g=$(grep -n "dotfiles-guard" "$a" | head -n 1 | cut -d: -f1)
  b=$(grep -n "setting up Homebrew prefixes" "$a" | head -n 1 | cut -d: -f1)
  m=$(grep -n "Activating home-manager" "$a" | head -n 1 | cut -d: -f1)
  test -n "$g" && test -n "$b" && test -n "$m" && test "$g" -lt "$b" && test "$g" -lt "$m"
'

check "no Stow ↔ Home Manager operation is unfinished (no journal)" \
  "test ! -e /Users/$HOST_USER/.local/state/stow-to-hm/$HOST.journal"
# The run lock is a flock on run.lock (the file stays): free unless a run, or its switch, works.
check "no stow-to-hm run holds the lock" \
  "perl -MFcntl=:flock -e 'exit 0 unless open(my \$h, q(<), shift); exit(flock(\$h, LOCK_EX | LOCK_NB) ? 0 : 1)' /Users/$HOST_USER/.local/state/stow-to-hm/run.lock"

# The active Home Manager generation tells who owns the links.
if ! run "test -L /Users/$HOST_USER/.local/state/home-manager/gcroots/current-home/home-files/.zshrc" >/dev/null 2>&1; then
  check_user "Home Manager leaves the dotfile links alone before the cutover (manageLinks = false)" '
    for target in .zshrc .gitconfig .config/git .config/nvim .config/ghostty .config/zed/settings.json \
      .config/herdr/config.toml .config/k9s/config.yaml ".config/btop/themes/catppuccin_mocha.theme"; do
      if [ -L "$HOME/$target" ]; then
        case "$(readlink "$HOME/$target")" in /nix/store/*) exit 1 ;; esac
      fi
    done
  '
  check_user "stow-to-hm --verify agrees (Stow)" "bash \"\$HOME/.dotfiles/_install/stow-to-hm.sh\" --verify --host $HOST"
  check_user "Stow links into the checkout are not dangling" '
    cd "$HOME" || exit 1
    for start in .config .local "Library/Application Support/Cursor"; do
      test -d "$start" || continue
      if find "$start" -type l -lname "*.dotfiles/*" ! -exec test -e {} \; -print | grep -q .; then exit 1; fi
    done
  '
  return 0
fi

check_user "Home Manager links every dotfile path of the table into the checkout" '
  files="$HOME/.local/state/home-manager/gcroots/current-home/home-files"
  list=$(mktemp) || exit 1
  (cd "$files" && find . -type l) > "$list" || exit 1
  linked=0 failed=0
  while IFS= read -r rel; do
    rel=${rel#./}
    src=$(realpath "$files/$rel" 2>/dev/null) || continue
    case "$src" in "$HOME/.dotfiles/"*) ;; *) continue ;; esac
    linked=$((linked + 1))
    if [ ! -L "$HOME/$rel" ] || [ "$(realpath "$HOME/$rel" 2>/dev/null)" != "$src" ]; then failed=1; fi
  done < "$list"
  rm -f "$list"
  test "$failed" -eq 0 && test "$linked" -ge 40
'

check_user "no Stow link is left (every link into the checkout is Home Manager's)" '
  cd "$HOME" || exit 1
  left=$( { find . \( -path ./Library -o -path ./.dotfiles -o -path ./.Trash -o -path ./.cache -o -path ./.local/state \) -prune -o -type l -print
    find "./Library/Application Support/Cursor" -type l -print; } 2>/dev/null |
    while IFS= read -r l; do
      case "$(readlink "$l")" in /nix/store/*) ;; *.dotfiles/*) echo "$l" ;; esac
    done)
  test -z "$left"
'

# Search the managed paths without descending into macOS privacy-protected folders.
check_user "Home Manager backed nothing up (no *.hm-backup)" '
  top=$(find "$HOME" -maxdepth 1 -name "*.hm-backup" -print -quit)
  nested=$(find "$HOME/.config" "$HOME/.local" "$HOME/.cursor" "$HOME/Library/Application Support/Cursor" \
    -name "*.hm-backup" -print -quit 2>/dev/null || true)
  test -z "$top$nested"
'

check_user "app state stays out of the checkout (real directories, linked files)" '
  for dir in .config/herdr .config/herdr/plugins/config .config/k9s .config/k9s/skins .config/btop/themes \
    .config/zed .config/lazygit .config/zim .local/bin; do
    test -d "$HOME/$dir" && test ! -L "$HOME/$dir" || exit 1
  done
  test -L "$HOME/.config/herdr/plugins/config/worktrunk/config.toml" && test -L "$HOME/.config/k9s/skins/catppuccin-mocha.yaml"
'

check_user "GUI configs are linked (Ghostty whole, Zed and Cursor file by file)" '
  test "$(realpath "$HOME/.config/ghostty")" = "$HOME/.dotfiles/ghostty/.config/ghostty" &&
    test "$(realpath "$HOME/.config/zed/settings.json")" = "$HOME/.dotfiles/zed/.config/zed/settings.json" &&
    test "$(realpath "$HOME/Library/Application Support/Cursor/User/settings.json")" = \
      "$HOME/.dotfiles/cursor/Library/Application Support/Cursor/User/settings.json"
'

check "the cutover recorded the Stow links for a rollback (complete record)" \
  "grep -Eq '^# end: [0-9]+ entries\$' /Users/$HOST_USER/.local/state/stow-to-hm/$HOST.links"

check_user "stow-to-hm --verify agrees" "bash \"\$HOME/.dotfiles/_install/stow-to-hm.sh\" --verify --host $HOST"
