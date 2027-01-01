#!/usr/bin/env bash
# dotfiles-guard — the read-only check that runs before anything of a workstation activation writes.
#
# nix-darwin runs it first in preActivation (before Homebrew, /etc, launchd, …:
# nix/modules/darwin/workstation/dotfiles-guard.nix) and Home Manager runs it again first in its
# own activation (nix/modules/home/base/dotfiles.nix). It refuses (exit 1) when
#   - a GNU Stow link into the checkout sits on a path Home Manager links, or on a directory above
#     one: Home Manager fails on a linked directory, and below a Stow-folded one it writes its links
#     into the checkout and backs up the repository's own files; or
#   - the generation has manageLinks = false while a dotfile target is still one of Home Manager's
#     links: its orphan cleanup would delete the links of a cut-over home (a switch from a checkout
#     without the cutover, `darwin-rebuild --rollback`). `just hm-to-stow` is the way back.
# It changes nothing, so a refused activation leaves the home directory exactly as it was.
#
# Usage: dotfiles-guard.sh <home> <checkout> <manageLinks: true|false> <hm-paths> <link-targets>
#   <hm-paths>      file: every path Home Manager links (any module's home.file) and the
#                   directories above, relative to <home>, one per line
#   <link-targets>  file: the my.dotfiles.links targets, relative to <home>, one per line
# Needs GNU realpath (-m); NIX_STORE_DIR overrides /nix/store (tests). Written for bash 3.2.
set -u

if [ $# -ne 5 ]; then
  echo "usage: dotfiles-guard.sh <home> <checkout> <true|false> <hm-paths> <link-targets>" >&2
  exit 2
fi
home=$1 checkout=$2 manage=$3 paths=$4 targets=$5
store=${NIX_STORE_DIR:-/nix/store}
case $manage in true | false) ;; *) echo "dotfiles-guard: manageLinks must be true or false, not '$manage'" >&2; exit 2 ;; esac
for list in "$paths" "$targets"; do
  [ -r "$list" ] || { echo "dotfiles-guard: cannot read $list" >&2; exit 2; }
done
checkout_real=$(realpath -m -- "$checkout") || { echo "dotfiles-guard: cannot resolve $checkout" >&2; exit 2; }

# Stow links on Home Manager's paths: symlinks outside the store that resolve into the checkout.
stow_links=()
while IFS= read -r rel || [ -n "$rel" ]; do
  [ -n "$rel" ] || continue
  entry=$home/$rel
  [ -L "$entry" ] || continue
  dest=$(readlink -- "$entry") || continue
  case $dest in "$store"/*) continue ;; esac
  resolved=$(realpath -m -- "$entry" 2>/dev/null) || continue
  case $resolved in "$checkout_real" | "$checkout_real"/*) stow_links+=("$entry -> $dest") ;; esac
done <"$paths"

# A generation without the dotfile links over a home whose dotfile links are Home Manager's.
hm_links=()
if [ "$manage" = false ]; then
  while IFS= read -r rel || [ -n "$rel" ]; do
    [ -n "$rel" ] || continue
    entry=$home/$rel
    [ -L "$entry" ] || continue
    case $(readlink -- "$entry") in "$store"/*-home-manager-files/*) hm_links+=("$entry") ;; esac
  done <"$targets"
fi

[ "${#stow_links[@]}" -eq 0 ] && [ "${#hm_links[@]}" -eq 0 ] && exit 0

if [ "${#stow_links[@]}" -gt 0 ]; then
  echo "Home Manager would link through these GNU Stow links into $checkout:" >&2
  for entry in "${stow_links[@]}"; do echo "  $entry" >&2; done
  echo "Unstow first: just stow-to-hm (_docs/workstation-cutover.md)." >&2
fi
if [ "${#hm_links[@]}" -gt 0 ]; then
  echo "This generation has my.dotfiles.manageLinks = false, but these dotfiles are Home Manager's links:" >&2
  for entry in "${hm_links[@]}"; do echo "  $entry" >&2; done
  echo "Activating it would delete them. Switch from the checkout that holds the cutover ($checkout)," >&2
  echo "or hand the links back to Stow first: just hm-to-stow (_docs/workstation-cutover.md)." >&2
fi
echo "Stopped before this activation changed anything in $home." >&2
exit 1
