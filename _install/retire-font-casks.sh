#!/usr/bin/env bash
# retire-font-casks — uninstalls the Homebrew font casks that the Nix fonts replace. Opt-in, once,
# on a nix-darwin workstation after its switch (runbook: _docs/workstation-cutover.md).
#
# nix/modules/darwin/workstation/fonts.nix installs the fonts into /Library/Fonts/Nix Fonts, but
# homebrew.onActivation.cleanup = "none" keeps the casks of brew/Brewfile.88-fonts, so macOS sees
# every family twice. This removes exactly those casks — each one only while it is installed and
# its Nix replacement is in /Library/Fonts/Nix Fonts. Nothing else is uninstalled.
#
# Usage: retire-font-casks.sh [--dry-run] [--yes]     (just retire-font-casks)
#        retire-font-casks.sh --list                 the casks it knows
# Env (tests): NIX_FONTS_DIR (default /Library/Fonts/Nix Fonts), NIX_HOMEBREW_MARKER.
set -euo pipefail

FONTS_DIR="${NIX_FONTS_DIR:-/Library/Fonts/Nix Fonts}"
MARKER="${NIX_HOMEBREW_MARKER:-/opt/homebrew/.managed_by_nix_darwin}"
DRY_RUN=0 YES=0

# The casks of brew/Brewfile.88-fonts and a file name of the Nix font that replaces each
# (fonts.nix: the package next to the cask's name). _test/cutover-test.sh keeps the list in sync.
FONT_CASKS=(
  "font-cascadia-mono:CascadiaMono-*"
  "font-fira-code:FiraCode-*"
  "font-hack-nerd-font:HackNerdFont-*"
  "font-inconsolata:Inconsolata-*"
  "font-jetbrains-mono:JetBrainsMono-*"
  "font-jetbrains-mono-nerd-font:JetBrainsMonoNerdFont-*"
  "font-lilex-nerd-font:LilexNerdFont-*"
  "font-meslo-lg-nerd-font:MesloLG*NerdFont-*"
  "font-open-sans:OpenSans-*"
  "font-ubuntu:Ubuntu-*"
)

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    -n | --dry-run) DRY_RUN=1 ;;
    -y | --yes) YES=1 ;;
    -h | --help) sed -n '2,/^# Env/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --list) for entry in "${FONT_CASKS[@]}"; do echo "${entry%%:*}"; done; exit 0 ;;
    *) die "unknown argument: $1 (options: --dry-run, --yes)" ;;
  esac
  shift
done

[ "$(uname -s)" = Darwin ] || die "macOS only"
[ -e "$MARKER" ] ||
  die "this Mac's Homebrew is not nix-darwin's ($MARKER is missing) — here the fonts come from these casks; nothing to retire"
command -v brew >/dev/null 2>&1 || die "brew not found"
[ -d "$FONTS_DIR" ] || die "$FONTS_DIR does not exist — switch first (just nix-switch), then run this again"

installed="$(brew list --cask -1 2>/dev/null)" || die "brew list --cask failed"
retire=() kept=() absent=()
for entry in "${FONT_CASKS[@]}"; do
  cask="${entry%%:*}" pattern="${entry#*:}"
  if ! printf '%s\n' "$installed" | grep -qxF -- "$cask"; then
    absent+=("$cask")
  elif [ -n "$(find "$FONTS_DIR" -type f -name "$pattern" -print 2>/dev/null | head -n 1)" ]; then
    retire+=("$cask")
  else
    kept+=("$cask (no $pattern in $FONTS_DIR)")
  fi
done

info "Font casks the Nix fonts replace (${#FONT_CASKS[@]}):"
for cask in ${retire[@]+"${retire[@]}"}; do echo "    uninstall  $cask"; done
for cask in ${kept[@]+"${kept[@]}"}; do echo "    keep       $cask — its Nix font is missing; switch first"; done
for cask in ${absent[@]+"${absent[@]}"}; do echo "    gone       $cask (not installed)"; done
if [ "${#retire[@]}" -eq 0 ]; then info "Nothing to uninstall."; exit 0; fi
if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; exit 0; fi
if [ "$YES" -eq 0 ]; then
  [ -t 0 ] || die "no terminal to ask on — re-run with --yes"
  printf 'Uninstall these %d font cask(s)? [y/N] ' "${#retire[@]}"
  read -r answer
  case "$answer" in [Yy]*) ;; *) die "aborted — nothing changed" ;; esac
fi
brew uninstall --cask "${retire[@]}"
info "Uninstalled ${#retire[@]} font cask(s). Apps that had the fonts open pick up the Nix copies after a restart."
