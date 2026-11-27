#!/usr/bin/env bash
# dock-sync-test — fail when the Nix Dock and _macOS/dock-apps.sh describe different Docks.
#
# pikachu keeps building its Dock from _macOS/dock-apps.sh (dock.sh, `mkdock`) until the
# Stow/Homebrew cutover, while Nix workstations get nix/modules/darwin/workstation/dock.nix. Until
# the old path is retired both lists must match: apps, spacers and folders, in order, including
# each folder's view, display and sort.
#
# The Nix side is evaluated for every workstation in nix/hosts/hosts.toml — after nix-darwin turned
# the list into Dock tiles — and printed in dock-apps.sh's vocabulary (`SPACER`,
# `path|view|display|sort` with $HOME expanded to that host's home), so a mismatch is a readable diff.
#
# Needs Nix: a local `nix`, else the Lima eval VM (_test/nix-eval.sh; the host has no Nix).
# Usage: _test/dock-sync-test.sh
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOCK_APPS="$REPO/_macOS/dock-apps.sh"

die() { echo "ERROR: $*" >&2; exit 1; }
[[ -f "$DOCK_APPS" ]] || die "$DOCK_APPS not found"

# One block per workstation: `@host <name> <home>`, then `app <entry>` and `folder <entry>` lines.
# @REPO@ is replaced below (bash would expand Nix's ${…} in an unquoted heredoc).
read -r -d '' EXPR <<'NIX' || true
let
  flake = builtins.getFlake "path:@REPO@/nix";
  inherit (flake.inputs.nixpkgs) lib;
  workstations = lib.filterAttrs (_: h: h.role == "workstation") flake.lib.hosts;

  # nix-darwin's tile numbers, named like dock-apps.sh's view|display|sort fields.
  view = { "0" = "auto"; "1" = "fan"; "2" = "grid"; "3" = "list"; };
  display = { "0" = "stack"; "1" = "folder"; };
  sort = { "1" = "name"; "2" = "dateadded"; "3" = "datemodified"; "4" = "datecreated"; "5" = "kind"; };
  lookup = names: n: names.${toString n} or "unknown-${toString n}";

  # dock-apps.sh knows apps and regular spacers only; anything else shows up in the diff.
  app = t:
    if !(t ? tile-type) then t.tile-data.file-data._CFURLString
    else if t.tile-type == "spacer-tile" then "SPACER"
    else "unsupported ${t.tile-type}";
  folder = t:
    let d = t.tile-data; in
    if (t.tile-type or "") != "directory-tile" then "unsupported ${t.tile-type or "tile"}"
    else lib.concatStringsSep "|" [
      (lib.removePrefix "file://" d.file-data._CFURLString)
      (lookup view d.showas)
      (lookup display d.displayas)
      (lookup sort d.arrangement)
    ];

  block = name: _:
    let
      c = flake.darwinConfigurations.${name}.config;
      inherit (c.system.defaults) dock;
    in
    [ "@host ${name} ${c.users.users.${c.system.primaryUser}.home}" ]
    ++ map (t: "app ${app t}") (if dock.persistent-apps == null then [ ] else dock.persistent-apps)
    ++ map (t: "folder ${folder t}") (if dock.persistent-others == null then [ ] else dock.persistent-others);
in
lib.concatStringsSep "\n" (lib.flatten (lib.mapAttrsToList block workstations)) + "\n"
NIX
EXPR="${EXPR//@REPO@/$REPO}"

nix_eval() {
  if command -v nix >/dev/null 2>&1; then
    nix --extra-experimental-features 'nix-command flakes' eval --impure --raw --expr "$EXPR"
  else
    # The VM mounts $HOME at the same path; the expression travels on stdin.
    # shellcheck disable=SC2016 # $(cat) expands in the VM.
    "$REPO/_test/nix-eval.sh" run \
      '/nix/var/nix/profiles/default/bin/nix --extra-experimental-features "nix-command flakes" eval --impure --raw --expr "$(cat)"' \
      <<<"$EXPR"
  fi
}

# dock-apps.sh's lists, with $HOME set to the host's home.
expected() {
  HOME="$1" bash -c '
    set -euo pipefail
    # shellcheck source=/dev/null
    source "$1"
    for app in "${DOCK_APPS[@]}"; do printf "app %s\n" "$app"; done
    for folder in "${DOCK_FOLDERS[@]}"; do printf "folder %s\n" "$folder"; done
  ' _ "$DOCK_APPS"
}

echo "==> Evaluating the Nix Dock of every workstation" >&2
actual="$(nix_eval)" || die "could not evaluate the workstation Dock (see above)"

hosts=0 failed=0 host="" home="" lines=()
check_host() {
  [[ -n "$host" ]] || return 0
  hosts=$((hosts + 1))
  if diff -u --label "_macOS/dock-apps.sh (HOME=$home)" --label "nix: $host" \
    <(expected "$home") <(printf '%s\n' ${lines[@]+"${lines[@]}"}); then
    echo "OK    $host: Nix Dock matches _macOS/dock-apps.sh (${#lines[@]} entries)"
  else
    echo "FAIL  $host: Nix Dock and _macOS/dock-apps.sh diverge (diff above)"
    failed=$((failed + 1))
  fi
}
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  if [[ "$line" == "@host "* ]]; then
    check_host
    read -r _ host home <<<"$line"
    lines=()
  else
    lines+=("$line")
  fi
done <<<"$actual"
check_host

[[ $hosts -gt 0 ]] || die "no workstation in nix/hosts/hosts.toml — nothing was compared"
[[ $failed -eq 0 ]] || die "$failed workstation Dock(s) out of sync — update dock.nix and dock-apps.sh together"
echo "==> Dock lists are in sync ($hosts workstation(s))"
