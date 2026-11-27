#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2088 # Nix code in single quotes; "~/…" in messages is display text
# stow-to-hm — hand a workstation's dotfile links from GNU Stow to Home Manager, and back.
#
# Runbook: _docs/workstation-cutover.md. Run it from the checkout the links point into
# (my.dotfiles.path, ~/.dotfiles) as the host's user, after the host's first darwin-rebuild
# switch — that one leaves Stow's links alone (manageLinks = false).
#
# Usage: stow-to-hm.sh [--host <name>] [--dry-run] [--yes] [--no-build]   Stow → Home Manager
#        stow-to-hm.sh --rollback [--host <name>] [--dry-run] [--yes]     Home Manager → Stow
#        stow-to-hm.sh --verify [--host <name>]                           check the current state
#   --host <name>  registry host (default: this Mac's LocalHostName)
#   --dry-run      print the plan, change nothing
#   --yes          do not ask before changing anything
#   --no-build     skip the test build of the system before unstowing
#
# Cutover: checks every target of the host's my.dotfiles.links, sets manageLinks = true in
# nix/hosts/<host>.nix and builds the system, records every Stow link of the linked packages
# (~/.local/state/stow-to-hm/<host>.links), runs `stow -D` and removes the Stow links it skips
# (ignored paths). You switch afterwards. A failed check changes nothing; a failure after the
# first change puts the Stow links and the host file back.
# Rollback: sets manageLinks = false, replaces Home Manager's dotfile links with the recorded
# Stow links, runs `stow` for those packages (new files; skipped without Stow). You switch afterwards.
#
# The copy-based configs (claude settings.json, clauth profiles.toml, t3 overlays) are never
# linked or unlinked. Env: STOW (the stow command, default `stow`). Written for /bin/bash 3.2.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
NIXF=(--extra-experimental-features 'nix-command flakes')
NAME_RE='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
TAB="$(printf '\t')"
STOW="${STOW:-stow}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/stow-to-hm"
# Unstowed as well, although Home Manager links nothing of it: claude's only Stow link is the
# accidental ~/mcp-servers.json (_install/claude.sh merges that file from the checkout).
EXTRA_PACKAGES=(claude)
# Copy-based packages: nothing may link them (claude/AGENTS.md, clauth/AGENTS.md, t3/AGENTS.md).
FORBIDDEN_PACKAGES=(clauth t3)
FORBIDDEN_SOURCE="claude/.claude/settings.json"
# The opt-in line in nix/hosts/<host>.nix (pikachu.nix ships it as false).
OPT_RE='^[^#]*my\.dotfiles\.manageLinks[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*;'

MODE=cutover HOST="" DRY_RUN=0 YES=0 BUILD=1
NIX="" FLAKE="" IN_GIT=0 HOST_USER="" DOTFILES="" DOTFILES_REL="" MANAGE="" HOST_FILE="" MANIFEST=""
HOST_FILE_BACKUP="" HOST_FILE_CREATED=0 HOST_FILE_CHANGED=0 MANIFEST_WRITTEN=0 IN_FLIGHT=""
LINK_T=() LINK_S=() PACKAGES=() SCAN_P=() SCAN_R=() SCAN_D=() PROBLEMS=()

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }
info() { echo "==> $*"; }

usage() { sed -n '9,15p' "$0" | sed 's/^# \{0,1\}//'; }

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --host) [ $# -ge 2 ] || die "--host needs a value"; HOST="$2"; shift 2 ;;
      --host=*) HOST="${1#*=}"; shift ;;
      --rollback) MODE=rollback; shift ;;
      --verify) MODE=verify; shift ;;
      -n | --dry-run) DRY_RUN=1; shift ;;
      -y | --yes) YES=1; shift ;;
      --no-build) BUILD=0; shift ;;
      -h | --help) usage; exit 0 ;;
      *) usage >&2; die "unknown argument: $1" ;;
    esac
  done
}

# ── Setup ────────────────────────────────────────────────────────────────
find_nix() {
  local n
  for n in "$(command -v nix 2>/dev/null || true)" /run/current-system/sw/bin/nix /nix/var/nix/profiles/default/bin/nix; do
    if [ -n "$n" ] && [ -x "$n" ]; then NIX="$n"; return 0; fi
  done
  die "Nix is not installed — see the prerequisites in _docs/workstation-cutover.md"
}

preflight() {
  [ "$(uname -s)" = Darwin ] || die "macOS only"
  [ "$(id -u)" -ne 0 ] || die "run this as the host's user, not as root"
  command -v realpath >/dev/null 2>&1 || die "realpath not found (macOS 13+ or coreutils)"
  if [ -z "$HOST" ]; then
    HOST="$(scutil --get LocalHostName 2>/dev/null || true)"
    [ -n "$HOST" ] || die "cannot read this Mac's LocalHostName — pass --host <name>"
  fi
  [[ "$HOST" =~ $NAME_RE ]] || die "invalid host name '$HOST' — pass --host <name>"
  grep -Eq "^[[:space:]]*\[[[:space:]]*\"?$HOST\"?[[:space:]]*\][[:space:]]*(#.*)?$" "$REPO/nix/hosts/hosts.toml" ||
    die "$HOST is not in nix/hosts/hosts.toml — pass --host <name> (default: this Mac's LocalHostName)"
  [ -x /run/current-system/sw/bin/darwin-rebuild ] ||
    die "nix-darwin is not active here yet — first switch $HOST with manageLinks = false (_docs/workstation-cutover.md)"
  if [ "$MODE" = cutover ] && ! command -v "$STOW" >/dev/null 2>&1; then
    die "GNU Stow not found ('$STOW') — install it or point STOW at it"
  fi
  find_nix
  if git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    FLAKE="$REPO/nix" IN_GIT=1 # a git+file flake: a new host file must be staged to be seen
  else
    FLAKE="path:$REPO/nix" # a tree without .git (the Tart lab rsyncs one)
  fi
  HOST_FILE="$REPO/nix/hosts/$HOST.nix"
  MANIFEST="$STATE_DIR/$HOST.links"
}

nix_eval() { "$NIX" "${NIXF[@]}" eval --raw "$@"; }

evaluate_host() {
  local out role
  out="$(nix_eval "$FLAKE#lib.hosts.$HOST" --apply 'h: h.role + "\t" + h.user')" ||
    die "cannot evaluate $FLAKE#lib.hosts.$HOST — see the error above"
  IFS="$TAB" read -r role HOST_USER <<<"$out"
  [ "$role" = workstation ] ||
    die "$HOST is a $role — only workstations move from Stow to Home Manager (servers start with it)"
  [ "$HOST_USER" = "$(id -un)" ] ||
    die "the registry gives $HOST the user $HOST_USER, but this is $(id -un) — log in as $HOST_USER"
}

# Reads my.dotfiles of the host's Home Manager user: MANAGE, DOTFILES, LINK_T/LINK_S (target, source).
read_links() {
  local out kind a b
  out="$(nix_eval "$FLAKE#darwinConfigurations.$HOST.config.home-manager.users.$HOST_USER.my.dotfiles" --apply '
    d: builtins.concatStringsSep "\n" (
      [ "manage\t${if d.manageLinks then "true" else "false"}" "path\t${d.path}" ]
      ++ map (t: "link\t${t}\t${d.links.${t}}") (builtins.attrNames d.links)
    )')" || return 1
  MANAGE="" DOTFILES="" LINK_T=() LINK_S=()
  while IFS="$TAB" read -r kind a b; do
    case "$kind" in
      manage) MANAGE="$a" ;;
      path) DOTFILES="$a" ;;
      link) LINK_T+=("$a") LINK_S+=("$b") ;;
    esac
  done <<<"$out"
  [ -n "$MANAGE" ] && [ -n "$DOTFILES" ] && [ "${#LINK_T[@]}" -gt 0 ]
}

contains() { # <needle> <haystack...>
  local needle="$1" item
  shift
  for item in "$@"; do [ "$item" = "$needle" ] && return 0; done
  return 1
}

# Whether ~/<rel> lies on one of the paths given: the path itself, below one, or above one.
overlaps() { # <rel> <paths...>
  local rel="$1" p
  shift
  for p in "$@"; do
    case "$rel" in "$p" | "$p"/*) return 0 ;; esac
    case "$p" in "$rel"/*) return 0 ;; esac
  done
  return 1
}

setup_links() {
  local s pkg
  read_links || die "cannot evaluate the link table of $HOST — see the error above"
  [ -d "$DOTFILES" ] || die "my.dotfiles.path $DOTFILES does not exist"
  [ "$(cd "$DOTFILES" && pwd -P)" = "$REPO" ] ||
    die "the links point into $DOTFILES, but this script runs from $REPO — run it from $DOTFILES"
  case "$DOTFILES" in "$HOME"/*) DOTFILES_REL="${DOTFILES#"$HOME"/}" ;; *) DOTFILES_REL="" ;; esac
  PACKAGES=()
  for s in "${LINK_S[@]}"; do
    pkg="${s%%/*}"
    if contains "$pkg" "${FORBIDDEN_PACKAGES[@]}" || [ "$s" = "$FORBIDDEN_SOURCE" ]; then
      die "the link table links the copy-based $s — fix nix/modules/home/base/dotfiles.nix"
    fi
    [ -d "$DOTFILES/$pkg" ] || die "no Stow package $pkg in $DOTFILES"
    contains "$pkg" ${PACKAGES[@]+"${PACKAGES[@]}"} || PACKAGES+=("$pkg")
  done
  for pkg in "${EXTRA_PACKAGES[@]}"; do
    if [ -d "$DOTFILES/$pkg" ] && ! contains "$pkg" "${PACKAGES[@]}"; then PACKAGES+=("$pkg"); fi
  done
}

# ── Links ────────────────────────────────────────────────────────────────
is_hm_link() { [ -L "$1" ] && case "$(readlink "$1")" in /nix/store/*-home-manager-files/*) true ;; *) false ;; esac; }

# What Stow writes into a link at ~/<rel>: one ../ per directory level, then the checkout.
stow_prefix() {
  local rest="$1" prefix=""
  while :; do
    case "$rest" in */*) rest="${rest#*/}" prefix="../$prefix" ;; *) break ;; esac
  done
  printf '%s' "$prefix"
}

# A Stow link of <pkg> at ~/<rel> points at <checkout>/<pkg>/<rel>: written the way Stow writes
# it, or resolving to it. Home Manager's links point into /nix/store.
is_stow_link() { # <pkg> <rel>
  local link="$HOME/$2" dest real src
  [ -L "$link" ] || return 1
  dest="$(readlink "$link")" || return 1
  case "$dest" in /nix/store/*) return 1 ;; esac
  if [ -n "$DOTFILES_REL" ] && [ "$dest" = "$(stow_prefix "$2")$DOTFILES_REL/$1/$2" ]; then
    return 0
  fi
  real="$(realpath "$link" 2>/dev/null)" && src="$(realpath "$DOTFILES/$1/$2" 2>/dev/null)" &&
    [ "$real" = "$src" ]
}

# Walks a package the way Stow mirrors it into $HOME — down through real directories only —
# and collects its links in SCAN_P/SCAN_R/SCAN_D (package, path below $HOME, link target). Unlike
# `stow -D` it ignores the ignore lists, so it also finds links an older Stow run made.
scan_dir() { # <pkg> <dir below the package, "" for its root>
  local pkg="$1" dir="$2" base item name rel
  base="$DOTFILES/$pkg${dir:+/$dir}"
  for item in "$base"/* "$base"/.[!.]* "$base"/..?*; do
    [ -e "$item" ] || [ -L "$item" ] || continue
    name="${item##*/}"
    case "$name" in .git | .stow-local-ignore) continue ;; esac
    rel="${dir:+$dir/}$name"
    if is_stow_link "$pkg" "$rel"; then
      SCAN_P+=("$pkg") SCAN_R+=("$rel") SCAN_D+=("$(readlink "$HOME/$rel")")
    elif [ -d "$item" ] && [ ! -L "$item" ] && [ -d "$HOME/$rel" ] && [ ! -L "$HOME/$rel" ]; then
      scan_dir "$pkg" "$rel"
    fi
  done
}

scan() {
  local pkg
  SCAN_P=() SCAN_R=() SCAN_D=()
  for pkg in "${PACKAGES[@]}"; do scan_dir "$pkg" ""; done
}

hm_link_count() {
  local t n=0
  for t in "${LINK_T[@]}"; do if is_hm_link "$HOME/$t"; then n=$((n + 1)); fi; done
  echo "$n"
}

run_stow() { "$STOW" -d "$DOTFILES" -t "$HOME" "$@"; }

write_manifest() {
  local i=0
  mkdir -p "$STATE_DIR"
  {
    echo "# Stow links of $HOST before the Stow → Home Manager cutover ($(date -u +%Y-%m-%dT%H:%M:%SZ))."
    echo "# package<TAB>path below \$HOME<TAB>link target — restored by: _install/stow-to-hm.sh --rollback"
    while [ "$i" -lt "${#SCAN_R[@]}" ]; do
      printf '%s\t%s\t%s\n' "${SCAN_P[$i]}" "${SCAN_R[$i]}" "${SCAN_D[$i]}"
      i=$((i + 1))
    done
  } >"$MANIFEST.tmp"
  mv "$MANIFEST.tmp" "$MANIFEST"
  MANIFEST_WRITTEN=1
}

# Recreates every recorded Stow link whose path is free again.
restore_manifest() {
  local pkg rel dest link restored=0
  [ -f "$MANIFEST" ] || return 0
  while IFS="$TAB" read -r pkg rel dest; do
    case "$pkg" in '' | '#'*) continue ;; esac
    link="$HOME/$rel"
    if [ -L "$link" ] || [ -e "$link" ]; then
      [ "$(readlink "$link" 2>/dev/null || true)" = "$dest" ] ||
        warn "~/$rel is taken — not restoring its Stow link ($dest)"
      continue
    fi
    mkdir -p -- "$(dirname -- "$link")"
    ln -s -- "$dest" "$link"
    restored=$((restored + 1))
  done <"$MANIFEST"
  info "Restored $restored recorded Stow link(s) from $MANIFEST"
}

manifest_packages() { # unique packages of the manifest, one per line
  [ -f "$MANIFEST" ] || return 0
  awk -F '\t' '!/^#/ && NF >= 3 && !seen[$1]++ { print $1 }' "$MANIFEST"
}

# ── Opt-in (nix/hosts/<host>.nix) ────────────────────────────────────────
opt_in_value() { # the value of the opt-in line, "" when there is none
  [ -f "$HOST_FILE" ] || return 0
  { grep -E "$OPT_RE" "$HOST_FILE" || true; } | sed -E 's/.*manageLinks[[:space:]]*=[[:space:]]*(true|false).*/\1/' | head -n 1
}

set_opt_in() { # <true|false>
  local value="$1" n tmp
  if [ ! -f "$HOST_FILE" ]; then
    printf '%s\n' \
      "# $HOST — per-host overrides (loaded by nix/lib/mkDarwin.nix when present)." \
      '{ host, ... }:' \
      '{' \
      '  # Stow → Home Manager cutover (_docs/workstation-cutover.md), set by _install/stow-to-hm.sh.' \
      "  home-manager.users.\${host.user}.my.dotfiles.manageLinks = $value;" \
      '}' >"$HOST_FILE"
    HOST_FILE_CREATED=1
    if [ "$IN_GIT" -eq 1 ]; then git -C "$REPO" add -- "nix/hosts/$HOST.nix"; fi
    info "Created nix/hosts/$HOST.nix (manageLinks = $value)"
    return 0
  fi
  tmp="$(mktemp "${TMPDIR:-/tmp}/stow-to-hm.XXXXXX")"
  n="$(grep -cE "$OPT_RE" "$HOST_FILE" || true)"
  case "$n" in
    1)
      sed -E "s/^([^#]*my\\.dotfiles\\.manageLinks[[:space:]]*=[[:space:]]*)(true|false)([[:space:]]*;)/\\1$value\\3/" \
        "$HOST_FILE" >"$tmp"
      ;;
    0)
      # No opt-in line yet: add one before the module's closing brace (evaluation checks it).
      if ! awk -v value="$value" '
        { line[NR] = $0 } $0 == "}" { last = NR }
        END {
          if (!last) exit 3
          for (i = 1; i <= NR; i++) {
            if (i == last) {
              print "  # Stow → Home Manager cutover (_docs/workstation-cutover.md), set by _install/stow-to-hm.sh."
              print "  home-manager.sharedModules = [ { my.dotfiles.manageLinks = " value "; } ];"
            }
            print line[i]
          }
        }' "$HOST_FILE" >"$tmp"; then
        rm -f "$tmp"
        die "nix/hosts/$HOST.nix has no closing '}' line — add: home-manager.sharedModules = [ { my.dotfiles.manageLinks = $value; } ];"
      fi
      ;;
    *) rm -f "$tmp"; die "nix/hosts/$HOST.nix sets my.dotfiles.manageLinks $n times — keep one line" ;;
  esac
  if [ -z "$HOST_FILE_BACKUP" ]; then
    HOST_FILE_BACKUP="$(mktemp "${TMPDIR:-/tmp}/stow-to-hm.XXXXXX")"
    cat "$HOST_FILE" >"$HOST_FILE_BACKUP"
  fi
  cat "$tmp" >"$HOST_FILE"
  rm -f "$tmp"
  HOST_FILE_CHANGED=1
  info "nix/hosts/$HOST.nix: manageLinks = $value"
}

revert_opt_in() {
  if [ "$HOST_FILE_CREATED" -eq 1 ]; then
    if [ "$IN_GIT" -eq 1 ]; then git -C "$REPO" rm --cached --quiet -- "nix/hosts/$HOST.nix" >/dev/null 2>&1 || true; fi
    rm -f "$HOST_FILE"
    info "Removed nix/hosts/$HOST.nix again"
  elif [ "$HOST_FILE_CHANGED" -eq 1 ]; then
    cat "$HOST_FILE_BACKUP" >"$HOST_FILE"
    info "nix/hosts/$HOST.nix is back as it was"
  fi
  HOST_FILE_CREATED=0 HOST_FILE_CHANGED=0
}

# Sets the opt-in unless the host already evaluates to it, then proves it by evaluation.
apply_opt_in() { # <true|false>
  [ "$MANAGE" != "$1" ] || return 0
  set_opt_in "$1"
  if ! read_links || [ "$MANAGE" != "$1" ]; then
    revert_opt_in
    die "nix/hosts/$HOST.nix does not evaluate to manageLinks = $1 — nothing else changed"
  fi
}

confirm() {
  local answer
  [ "$YES" -eq 0 ] || return 0
  [ -t 0 ] || die "no terminal to ask on — re-run with --yes"
  printf '%s [y/N] ' "$1"
  read -r answer
  case "$answer" in [Yy]*) ;; *) die "aborted — nothing changed" ;; esac
}

list() { # <title> <paths...> — prints at most 12
  local title="$1" n=0 item
  shift
  [ $# -gt 0 ] || return 0
  echo "    $title"
  for item in "$@"; do
    n=$((n + 1))
    if [ "$n" -gt 12 ]; then echo "      … and $(($# - 12)) more"; break; fi
    echo "      ~/$item"
  done
}

print_problems() {
  local p
  for p in "${PROBLEMS[@]}"; do echo "    - $p" >&2; done
}

# Undoes a cutover or rollback that stopped half way (also on Ctrl-C).
on_exit() {
  local rc=$?
  case "$IN_FLIGHT" in
    cutover)
      IN_FLIGHT=""
      warn "the cutover did not finish — putting the Stow links and nix/hosts/$HOST.nix back"
      if [ "$MANIFEST_WRITTEN" -eq 1 ]; then restore_manifest; fi
      revert_opt_in
      ;;
    rollback)
      IN_FLIGHT=""
      warn "the rollback did not finish — run it again: $0 --rollback --host $HOST"
      ;;
  esac
  if [ -n "$HOST_FILE_BACKUP" ]; then rm -f "$HOST_FILE_BACKUP"; fi
  exit "$rc"
}

# ── Cutover ──────────────────────────────────────────────────────────────
# Every target must be free once Stow's links are gone; collects PROBLEMS otherwise.
check_targets() { # <phase: before|after>
  local i=0 t s anc rest blocked
  PROBLEMS=()
  while [ "$i" -lt "${#LINK_T[@]}" ]; do
    t="${LINK_T[$i]}" s="${LINK_S[$i]}"
    i=$((i + 1))
    [ -e "$DOTFILES/$s" ] || PROBLEMS+=("~/$t: its source $s is missing in the checkout")
    if [ -e "$HOME/$t.hm-backup" ] || [ -L "$HOME/$t.hm-backup" ]; then
      PROBLEMS+=("~/$t.hm-backup exists (Home Manager never overwrites a backup) — move it away")
    fi
    # Directories above the target: real or missing — or, before unstowing, a Stow fold.
    anc="" rest="$t" blocked=0
    while :; do
      case "$rest" in */*) ;; *) break ;; esac
      anc="${anc:+$anc/}${rest%%/*}" rest="${rest#*/}"
      if [ -L "$HOME/$anc" ]; then
        if is_hm_link "$HOME/$anc"; then :
        elif [ "$1" = before ] && contains "$anc" ${SCAN_R[@]+"${SCAN_R[@]}"}; then :
        else PROBLEMS+=("~/$t: the directory ~/$anc above it links to $(readlink "$HOME/$anc") — move it away")
        fi
        blocked=1
        break
      elif [ -e "$HOME/$anc" ] && [ ! -d "$HOME/$anc" ]; then
        PROBLEMS+=("~/$t: ~/$anc above it is a file — move it away")
        blocked=1
        break
      fi
    done
    [ "$blocked" -eq 0 ] || continue
    if [ -L "$HOME/$t" ]; then
      if is_hm_link "$HOME/$t"; then :
      elif [ "$1" = before ] && contains "$t" ${SCAN_R[@]+"${SCAN_R[@]}"}; then :
      else PROBLEMS+=("~/$t links to $(readlink "$HOME/$t"), not by Stow — move it away")
      fi
    elif [ -e "$HOME/$t" ]; then
      PROBLEMS+=("~/$t exists — Home Manager would move it to ~/$t.hm-backup; move it away first")
    fi
  done
  [ "${#PROBLEMS[@]}" -eq 0 ]
}

cmd_cutover() {
  local i=0 t new=() gone=() opt
  setup_links
  scan
  opt="$(opt_in_value)"
  if [ "$MANAGE" = true ] && [ "${#SCAN_R[@]}" -eq 0 ]; then
    info "$HOST already hands its dotfile links to Home Manager (manageLinks = true, no Stow links)."
    echo "    Switch if you have not yet (just nix-switch), then check: just stow-to-hm --verify"
    return 0
  fi
  if ! check_targets before; then
    echo "ERROR: Home Manager cannot take over these paths — nothing changed:" >&2
    print_problems
    exit 1
  fi
  for t in "${LINK_T[@]}"; do
    overlaps "$t" ${SCAN_R[@]+"${SCAN_R[@]}"} || is_hm_link "$HOME/$t" || new+=("$t")
  done
  for t in ${SCAN_R[@]+"${SCAN_R[@]}"}; do overlaps "$t" "${LINK_T[@]}" || gone+=("$t"); done

  info "Stow → Home Manager on $HOST (user $HOST_USER, checkout $DOTFILES)"
  echo "    Home Manager links:  ${#LINK_T[@]} (${#new[@]} of them new)"
  echo "    stow -D:             ${PACKAGES[*]}"
  echo "    Stow links found:    ${#SCAN_R[@]} — recorded in $MANIFEST for --rollback"
  echo "    nix/hosts/$HOST.nix: manageLinks ${opt:-unset} → true"
  list "Gone afterwards (no Home Manager counterpart; --rollback restores them):" ${gone[@]+"${gone[@]}"}
  list "New (Stow links nothing there):" ${new[@]+"${new[@]}"}
  if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; return 0; fi
  confirm "Hand the dotfile links of $HOST to Home Manager?"

  IN_FLIGHT=cutover
  apply_opt_in true
  if [ "$BUILD" -eq 1 ]; then
    info "Building $HOST with Home Manager links (nothing is activated)…"
    "$NIX" "${NIXF[@]}" build --no-link "$FLAKE#darwinConfigurations.$HOST.system" || die "the build failed"
  fi
  if [ "${#SCAN_R[@]}" -gt 0 ]; then
    write_manifest
  elif [ -f "$MANIFEST" ]; then
    warn "no Stow links found — keeping the earlier record $MANIFEST"
  fi

  info "stow -D ${PACKAGES[*]}"
  run_stow -v -D "${PACKAGES[@]}" || die "stow -D failed"
  scan
  if [ "${#SCAN_R[@]}" -gt 0 ]; then
    info "Removing ${#SCAN_R[@]} Stow link(s) that stow -D skips (ignore lists)"
    for t in "${SCAN_R[@]}"; do rm -f -- "$HOME/$t"; done
    scan
  fi
  if [ "${#SCAN_R[@]}" -gt 0 ] || ! check_targets after; then
    for t in ${SCAN_R[@]+"${SCAN_R[@]}"}; do PROBLEMS+=("~/$t is still a Stow link"); done
    echo "ERROR: the home directory is not ready for Home Manager:" >&2
    print_problems
    exit 1
  fi
  IN_FLIGHT=""

  info "Stow no longer links ${PACKAGES[*]} on $HOST."
  cat <<EOF

Switch now — new shells start without your dotfiles until then:

    sudo darwin-rebuild switch --flake '$FLAKE#$HOST'      (just nix-switch)

Then check the result and commit the host file:

    bash $REPO/_install/stow-to-hm.sh --verify      (just stow-to-hm --verify)
    git -C $REPO add nix/hosts/$HOST.nix && git -C $REPO commit -m "🔧 chore(nix): hand $HOST's dotfile links to Home Manager"

Back to Stow at any time: just hm-to-stow (restores exactly the links recorded above).
EOF
}

# ── Rollback ─────────────────────────────────────────────────────────────
cmd_rollback() {
  local t pkg out removed=0 stow_pkgs=() opt
  setup_links
  opt="$(opt_in_value)"
  while IFS= read -r pkg; do
    if [ -n "$pkg" ]; then stow_pkgs+=("$pkg"); fi
  done <<<"$(manifest_packages)"
  [ "${#stow_pkgs[@]}" -gt 0 ] || stow_pkgs=("${PACKAGES[@]}")
  # The recorded links are enough to go back; without them only Stow can recreate the links.
  if ! command -v "$STOW" >/dev/null 2>&1; then
    [ -f "$MANIFEST" ] || die "GNU Stow not found ('$STOW') and no record in $MANIFEST — install Stow first"
    warn "GNU Stow not found ('$STOW') — restoring the recorded links only (new files need: just link)"
    stow_pkgs=()
  fi

  info "Home Manager → Stow on $HOST (user $HOST_USER, checkout $DOTFILES)"
  echo "    Home Manager links:  $(hm_link_count) of ${#LINK_T[@]} in place — removed"
  if [ -f "$MANIFEST" ]; then
    echo "    Stow links:          restored from $MANIFEST${stow_pkgs[0]:+, then: stow ${stow_pkgs[*]}}"
  else
    echo "    Stow links:          nothing recorded ($MANIFEST) — stow ${stow_pkgs[*]}"
  fi
  echo "    nix/hosts/$HOST.nix: manageLinks ${opt:-unset} → false"
  if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; return 0; fi
  confirm "Hand the dotfile links of $HOST back to Stow?"

  apply_opt_in false
  IN_FLIGHT=rollback
  for t in "${LINK_T[@]}"; do
    if is_hm_link "$HOME/$t"; then
      rm -f -- "$HOME/$t"
      removed=$((removed + 1))
    fi
  done
  info "Removed $removed Home Manager link(s)"
  restore_manifest
  if [ "${#stow_pkgs[@]}" -eq 0 ]; then
    :
  elif out="$(run_stow -n "${stow_pkgs[@]}" 2>&1)"; then
    run_stow -v "${stow_pkgs[@]}"
  else
    printf '%s\n' "$out" >&2
    warn "stow refused (above) — fix that, then run: just link"
  fi
  IN_FLIGHT=""

  cat <<EOF

Stow owns the dotfile links of $HOST again. Switch so the Home Manager generation drops them
(it warns "does not link into a Home Manager generation. Skipping delete." once per path —
expected):

    sudo darwin-rebuild switch --flake '$FLAKE#$HOST'      (just nix-switch)

Commit nix/hosts/$HOST.nix if the cutover was committed.
EOF
}

# ── Verify ───────────────────────────────────────────────────────────────
cmd_verify() {
  local i=0 t s link real src hm stray
  setup_links
  scan
  PROBLEMS=()
  if [ "$MANAGE" != true ]; then
    hm="$(hm_link_count)"
    [ "$hm" -eq 0 ] || PROBLEMS+=("manageLinks is false, yet $hm dotfile link(s) are Home Manager's — switch")
    if [ "${#PROBLEMS[@]}" -eq 0 ]; then
      info "OK: Stow links the dotfiles of $HOST (${#SCAN_R[@]} Stow links; manageLinks = false)"
      return 0
    fi
  else
    while [ "$i" -lt "${#LINK_T[@]}" ]; do
      t="${LINK_T[$i]}" s="${LINK_S[$i]}" link="$HOME/${LINK_T[$i]}"
      i=$((i + 1))
      if [ -e "$link.hm-backup" ] || [ -L "$link.hm-backup" ]; then PROBLEMS+=("~/$t.hm-backup exists"); fi
      if ! is_hm_link "$link"; then
        PROBLEMS+=("~/$t is not Home Manager's link ($(readlink "$link" 2>/dev/null || echo 'no symlink'))")
        continue
      fi
      real="$(realpath "$link" 2>/dev/null || true)" src="$(realpath "$DOTFILES/$s" 2>/dev/null || true)"
      [ -n "$real" ] && [ "$real" = "$src" ] || PROBLEMS+=("~/$t does not resolve to $DOTFILES/$s")
    done
    i=0
    while [ "$i" -lt "${#SCAN_R[@]}" ]; do
      PROBLEMS+=("~/${SCAN_R[$i]} is still a Stow link (${SCAN_D[$i]})")
      i=$((i + 1))
    done
    stray="$(find "$DOTFILES" -path "$DOTFILES/.git" -prune -o -type l -lname '/nix/store/*' \
      ! -name result ! -name 'result-*' -print 2>/dev/null | head -n 5 || true)"
    [ -z "$stray" ] || PROBLEMS+=("symlinks inside the checkout point into the Nix store: $(echo "$stray" | tr '\n' ' ')")
    if [ "${#PROBLEMS[@]}" -eq 0 ]; then
      info "OK: Home Manager links all ${#LINK_T[@]} dotfile paths of $HOST into $DOTFILES; no Stow links left"
      return 0
    fi
  fi
  echo "ERROR: $HOST is not in a clean state:" >&2
  print_problems
  exit 1
}

main() {
  parse_args "$@"
  trap on_exit EXIT
  preflight
  evaluate_host
  case "$MODE" in
    cutover) cmd_cutover ;;
    rollback) cmd_rollback ;;
    verify) cmd_verify ;;
  esac
}

main "$@"
