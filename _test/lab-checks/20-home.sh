# shellcheck shell=bash
# shellcheck disable=SC2016 # The commands are expanded by the remote login shell.
# Home Manager on a server without Homebrew. Sourced by nix-lab.sh verify.
[[ "$ROLE" == server ]] || return 0
check_user "zsh login exits without writing to stderr" '
  stderr=$(zsh -lic exit 2>&1 >/dev/null) && test -z "$stderr"
'

check_user "all server tools are on the login PATH" '
  for tool in git rg fd fzf bat eza zoxide atuin starship nvim tmux lazygit jq yq gh \
    node pnpm bun uv python3 go rustup direnv gitleaks claude codex herdr wt hunk tuicr; do
    command -v "$tool" >/dev/null || exit 1
  done
'

check_user "Home Manager links the server dotfiles into the checkout" '
  for target in .zshrc .zprofile .zshenv .gitconfig .config/git .config/nvim \
    .config/tmux .config/lazygit/config.yml .config/herdr/config.toml .config/worktrunk .config/hunk \
    .config/tuicr .config/starship.toml .config/atuin .config/zim/.zimrc; do
    entry="$HOME/$target"
    test -L "$entry" && resolved=$(realpath "$entry") || exit 1
    case "$resolved" in
      "$HOME/.dotfiles/"*) ;;
      *) exit 1 ;;
    esac
  done
'

check_user "git can read the global user name" '
  name=$(git config --global --get user.name) && test -n "$name"
'

# Search the managed paths without descending into macOS privacy-protected folders.
check_user "Home Manager left no backups in the home directory" '
  top_level=$(find "$HOME" -maxdepth 1 -name "*.hm-backup" -print -quit) &&
    nested=$(find "$HOME/.config" "$HOME/.local" -name "*.hm-backup" -print -quit) &&
    test -z "$top_level$nested"
'

check_user "Home Manager skips application deployment" '
  apps="$HOME/Applications/Home Manager Apps"
  test ! -e "$apps" && test ! -L "$apps"
'

# The full interactive config (zim, conf.d, starship, atuin, wt) only loads with a terminal.
check_user "interactive zsh in a terminal starts without errors or config warnings" '
  out=$(TERM=xterm-256color script -q /dev/null zsh -lic exit 2>&1)
  ! printf "%s" "$out" | grep -Eiq "unknown field|command not found|no such file|error|warning"
'

# The repo's .gitconfig signs every commit with the MacBook's GPG key; servers must still commit.
check_user "git can commit on the server (no GPG signing key needed)" '
  tmp=$(mktemp -d) && cd "$tmp" && git init -q && echo ok > f && git add f &&
    git commit -q -m test && rm -rf "$tmp"
'

check_user "herdr state stays out of the checkout (config dir is real, files are linked)" '
  test -d "$HOME/.config/herdr" && test ! -L "$HOME/.config/herdr" && test -L "$HOME/.config/herdr/config.toml"
'

# Home Manager must never write through a stale directory link into the checkout.
check_not "no symlink inside the checkout points into the Nix store" \
  "find /Users/$HOST_USER/.dotfiles -type l -lname '/nix/store/*' | grep -q ."
