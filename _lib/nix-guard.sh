#!/usr/bin/env bash
# nix-guard — stops a Homebrew + Stow setup step on a Mac where nix-darwin or Home Manager owns
# that job. Called by the justfile/Makefile targets, install.sh and _install/claude.sh.
#
#   nix-guard.sh brew <what>            refuses on nix-homebrew Macs (/opt/homebrew/.managed_by_nix_darwin):
#                                       nix-darwin installs Homebrew's packages from its own Brewfile and
#                                       pins the taps (nix/modules/darwin/workstation/homebrew.nix)
#   nix-guard.sh stow <what> [pkg...]   on nix-darwin Macs only (Linux, containers and plain Macs pass,
#                                       whatever Home Manager profile they have): refuses while a Stow ↔
#                                       Home Manager handover is unfinished, and where Home Manager links
#                                       a path of one of the packages (walked like Stow mirrors them into
#                                       $HOME). Without packages: where Home Manager owns the dotfile
#                                       links (~/.zshrc — after the cutover, on servers).
#   nix-guard.sh macos <what>           refuses on nix-darwin Macs: nix-darwin owns the macOS settings, the
#                                       Dock and /etc/pam.d/sudo_local there (_macOS/*.sh would write back
#                                       values the decisions changed, and sudo_local is a link into the store)
#   nix-guard.sh brewfile               prints the Brewfile in charge on a nix-homebrew Mac (nix-darwin's:
#                                       HOMEBREW_BUNDLE_FILE, else the one the active system names).
#                                       Exit 1 elsewhere (~/.Brewfile from brew/Brewfile.* is in charge),
#                                       2 when nix-darwin's is not found.
#
# brew/stow — exit 0: go ahead; 1: refused, the reason on stderr. Env (tests): NIX_HOMEBREW_MARKER,
# NIX_STORE_DIR, DARWIN_REBUILD (nix-darwin's darwin-rebuild: where it exists, nix-darwin manages
# this Mac). Written for /bin/bash 3.2.
set -u

kind="${1:-}" what="${2:-this step}"
if [ $# -ge 2 ]; then shift 2; else shift $#; fi # "$@": the packages
repo="$(cd "$(dirname "$0")/.." && pwd)"
marker="${NIX_HOMEBREW_MARKER:-/opt/homebrew/.managed_by_nix_darwin}"
store="${NIX_STORE_DIR:-/nix/store}"
rebuild="${DARWIN_REBUILD:-/run/current-system/sw/bin/darwin-rebuild}"
# Always this directory, like _install/stow-to-hm.sh (never XDG_STATE_HOME).
state="$HOME/.local/state/stow-to-hm"

is_hm_link() { [ -L "$1" ] && case "$(readlink "$1")" in "$store"/*-home-manager-files/*) true ;; *) false ;; esac; }

# The first path below $HOME that Home Manager links for package <pkg>, walking the package the way
# Stow mirrors it (down through real directories only): an HM link on the path or a directory
# above it. 1 when there is none.
hm_path() { # <pkg> <dir below the package, "" for its root>
  local base="$repo/$1${2:+/$2}" item name rel
  for item in "$base"/* "$base"/.[!.]* "$base"/..?*; do
    [ -e "$item" ] || [ -L "$item" ] || continue
    name="${item##*/}"
    case "$name" in .git | .stow-local-ignore) continue ;; esac
    rel="${2:+$2/}$name"
    if is_hm_link "$HOME/$rel"; then
      printf '%s\n' "$rel"
      return 0
    fi
    if [ -d "$item" ] && [ ! -L "$item" ] && [ -d "$HOME/$rel" ] && [ ! -L "$HOME/$rel" ]; then
      hm_path "$1" "$rel" && return 0
    fi
  done
  return 1
}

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
    # Only nix-darwin hands dotfile links from Stow to Home Manager (_install/stow-to-hm.sh).
    if [ "$(uname -s)" != Darwin ] || [ ! -x "$rebuild" ]; then exit 0; fi
    reason=""
    for j in "$state"/*.journal; do
      if [ -e "$j" ]; then
        reason="a Stow ↔ Home Manager handover is unfinished ($j) — settle it first: just stow-to-hm or just hm-to-stow"
        break
      fi
    done
    if [ -z "$reason" ] && [ $# -eq 0 ] && is_hm_link "$HOME/.zshrc"; then
      reason="Home Manager owns the dotfile links on this Mac (Stow → Home Manager cutover)"
    fi
    if [ -z "$reason" ]; then
      for pkg in "$@"; do
        if [ -d "$repo/$pkg" ] && path="$(hm_path "$pkg" "")"; then
          reason="Home Manager links ~/$path ($pkg) on this Mac (Stow → Home Manager cutover)"
          break
        fi
      done
    fi
    [ -n "$reason" ] || exit 0
    cat >&2 <<EOF
$what: $reason.
  A new config file: add it to my.dotfiles.links (nix/modules/home/base/dotfiles.nix), then: just nix-switch.
  Back to Stow: just hm-to-stow (_docs/workstation-cutover.md).
EOF
    exit 1
    ;;
  macos)
    [ -x "$rebuild" ] || exit 0
    cat >&2 <<EOF
$what: nix-darwin manages this Mac's settings, Dock and sudo_local (nix/modules/darwin/workstation/).
  Change them there, then: just nix-switch.
EOF
    exit 1
    ;;
  brewfile)
    [ -e "$marker" ] || exit 1
    # The active generation's Brewfile first: a shell opened before the last switch still has
    # the previous one in HOMEBREW_BUNDLE_FILE.
    f="$(grep -Eo "$store/[a-z0-9]+-Brewfile" /run/current-system/activate 2>/dev/null | head -n 1 || true)"
    if [ -z "$f" ] || [ ! -r "$f" ]; then
      f="${HOMEBREW_BUNDLE_FILE:-}"
      case "$f" in "$store"/*-Brewfile) ;; *) f="" ;; esac
    fi
    if [ -z "$f" ] || [ ! -r "$f" ]; then
      echo "nix-darwin's Brewfile not found (HOMEBREW_BUNDLE_FILE, /run/current-system/activate) — switch first: just nix-switch" >&2
      exit 2
    fi
    printf '%s\n' "$f"
    ;;
  *)
    echo "usage: nix-guard.sh brew <what> | stow <what> [package...] | macos <what> | brewfile" >&2
    exit 2
    ;;
esac
