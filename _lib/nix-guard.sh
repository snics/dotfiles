#!/usr/bin/env bash
# nix-guard — stops a Homebrew + Stow setup step on a Mac where nix-darwin or Home Manager owns
# that job. Called by the justfile/Makefile targets, install.sh and _install/claude.sh.
#
#   nix-guard.sh brew <what>   refuses on nix-homebrew Macs (/opt/homebrew/.managed_by_nix_darwin):
#                              nix-darwin installs Homebrew's packages from its own Brewfile and
#                              pins the taps (nix/modules/darwin/workstation/homebrew.nix)
#   nix-guard.sh stow <what>   refuses where Home Manager owns the dotfile links (after the Stow →
#                              Home Manager cutover) or a handover is unfinished
#
# Exit 0: go ahead (Homebrew + Stow Macs, Linux, containers). Exit 1: refused, the reason on
# stderr. Env (tests): NIX_HOMEBREW_MARKER, NIX_STORE_DIR. Written for /bin/bash 3.2.
set -u

kind="${1:-}" what="${2:-this step}"
marker="${NIX_HOMEBREW_MARKER:-/opt/homebrew/.managed_by_nix_darwin}"
store="${NIX_STORE_DIR:-/nix/store}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/stow-to-hm"

case "$kind" in
  brew)
    [ -e "$marker" ] || exit 0
    cat >&2 <<EOF
$what: nix-darwin manages Homebrew on this Mac (nix-homebrew: $marker).
  Formulae and casks: nix/modules/darwin/workstation/homebrew.nix (App Store apps: nix/hosts/<host>.nix),
  then: just nix-switch. Newer versions: update nix (the taps are pinned in nix/flake.lock), update brew.
EOF
    exit 1
    ;;
  stow)
    journal=""
    for j in "$state"/*.journal; do
      if [ -e "$j" ]; then journal="$j"; break; fi
    done
    if [ -n "$journal" ]; then
      reason="a Stow ↔ Home Manager handover is unfinished ($journal) — settle it first: just stow-to-hm or just hm-to-stow"
    elif [ -L "$HOME/.zshrc" ] && case "$(readlink "$HOME/.zshrc")" in "$store"/*-home-manager-files/*) true ;; *) false ;; esac; then
      reason="Home Manager owns the dotfile links on this Mac (Stow → Home Manager cutover)"
    else
      exit 0
    fi
    cat >&2 <<EOF
$what: $reason.
  A new config file: add it to my.dotfiles.links (nix/modules/home/base/dotfiles.nix), then: just nix-switch.
  Back to Stow: just hm-to-stow (_docs/workstation-cutover.md).
EOF
    exit 1
    ;;
  *)
    echo "usage: nix-guard.sh brew|stow <what>" >&2
    exit 2
    ;;
esac
