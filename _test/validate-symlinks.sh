#!/usr/bin/env bash
# Validate all stow package symlinks (dry-run)
set -euo pipefail

DOTFILES="${DOTFILES:-$HOME/.dotfiles}"
# Keep in sync with CLI_PACKAGES in justfile / Makefile.
CLI_PACKAGES="zsh git nvim tmux lazygit k9s tuicr hunk worktrunk herdr claude"
GUI_PACKAGES="ghostty zed cursor obsidian"
ALL_PACKAGES="$CLI_PACKAGES $GUI_PACKAGES"

command -v stow >/dev/null || { echo "ERROR: stow not found" >&2; exit 1; }
[[ -d "$DOTFILES" ]] || { echo "ERROR: $DOTFILES does not exist" >&2; exit 1; }
GUARD="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/_lib/nix-guard.sh"

errors=0
for pkg in $ALL_PACKAGES; do
  [[ -d "$DOTFILES/$pkg" ]] || continue # a package another branch added or removed
  # After the Stow → Home Manager cutover Stow no longer owns these links.
  if ! bash "$GUARD" stow "validate-symlinks" "$pkg" 2>/dev/null; then
    echo "  SKIP: $pkg (Home Manager links it)"
    continue
  fi
  # A conflict is "WARNING! stowing … would cause conflicts" with exit 1: test the status.
  if out="$(cd "$DOTFILES" && stow --simulate --restow -t "$HOME" "$pkg" 2>&1)"; then
    echo "  OK: $pkg"
  else
    echo "  FAIL: $pkg"
    printf '%s\n' "$out" | head -5
    errors=$((errors + 1))
  fi
done

if [ "$errors" -gt 0 ]; then
  echo ""
  echo "$errors package(s) failed."
  exit 1
fi
echo "All stow packages OK."
