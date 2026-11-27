#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2088 # Nix code in single quotes; "~/…" in messages is display text
# stow-to-hm — hand a workstation's dotfile links from GNU Stow to Home Manager, and back.
#
# Runbook: _docs/workstation-cutover.md. Run it from the checkout the links point into
# (my.dotfiles.path, ~/.dotfiles) as the host's user, after the host's first darwin-rebuild
# switch — that one leaves Stow's links alone (manageLinks = false).
#
# Usage: stow-to-hm.sh [--host <name>] [--dry-run] [--yes] [--no-build]               Stow → Home Manager
#        stow-to-hm.sh --rollback [--host <name>] [--dry-run] [--yes] [--no-build] [--restow]
#                                                                                      Home Manager → Stow
#        stow-to-hm.sh --verify [--host <name>]                                       check the current state
#   --host <name>  registry host (default: this Mac's LocalHostName)
#   --dry-run      print the plan, change nothing
#   --yes          do not ask before changing anything
#   --no-build     skip the test build of the system before the links change
#   --restow       rollback: run `stow` for the recorded packages after the exact replay (new files)
#
# Each direction is one operation through the switch and its verification: set the opt-in in
# nix/hosts/<host>.nix, swap the links, switch — sudo /run/current-system/sw/bin/darwin-rebuild
# switch --flake <this checkout>/nix#<host> — and verify. A failure or Ctrl-C before the switch
# puts everything back; after the switch the result stays when it verifies and is put back when not.
#
# State in ~/.local/state/stow-to-hm/ (never through symlinks; written via temp file + mv):
#   <host>.links    the Stow links before the cutover. Written once per cutover → rollback cycle,
#                   never overwritten (a new cycle archives it first); the rollback replays it
#                   exactly, and --verify checks it while Stow owns the links.
#   <host>.log      what every run did (append-only), including stray links a rerun removed.
#   <host>.journal  exists only while an operation runs. A killed run leaves it behind: the next
#                   run finishes that operation, `--rollback` undoes it; --verify fails meanwhile.
#
# The copy-based configs (claude settings.json, clauth profiles.toml, t3 overlays) are never
# linked or unlinked. Env: STOW (the stow command, default `stow`). Test hooks
# (_test/cutover-test.sh): DARWIN_REBUILD, NIX_STORE_DIR, STOW_TO_HM_TEST_SIGNAL_AT=<checkpoint>
# with STOW_TO_HM_TEST_SIGNAL=INT|KILL (the script signals itself there). Written for /bin/bash 3.2.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
NIXF=(--extra-experimental-features 'nix-command flakes')
NAME_RE='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
PKG_RE='^[A-Za-z0-9._-]+$'
TAB="$(printf '\t')"
STOW="${STOW:-stow}"
DARWIN_REBUILD="${DARWIN_REBUILD:-/run/current-system/sw/bin/darwin-rebuild}"
STORE="${NIX_STORE_DIR:-/nix/store}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/stow-to-hm"
# Unstowed as well, although Home Manager links nothing of it: claude's only Stow link is the
# accidental ~/mcp-servers.json (_install/claude.sh merges that file from the checkout).
EXTRA_PACKAGES=(claude)
# Copy-based packages: nothing may link them (claude/AGENTS.md, clauth/AGENTS.md, t3/AGENTS.md).
FORBIDDEN_PACKAGES=(clauth t3)
FORBIDDEN_SOURCE="claude/.claude/settings.json"
# The opt-in line in nix/hosts/<host>.nix (pikachu.nix ships it as false).
OPT_RE='^[^#]*my\.dotfiles\.manageLinks[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*;'
MANIFEST_V2='# stow-to-hm manifest v2'

MODE=cutover HOST="" DRY_RUN=0 YES=0 BUILD=1 RESTOW=0
NIX="" FLAKE="" IN_GIT=0 HOST_USER="" DOTFILES="" DOTFILES_REL="" MANAGE="" HOST_REL="" HOST_FILE=""
MANIFEST="" JOURNAL="" LOGFILE="" HOST_ORIG="" HM_RECORD="" CREATED="" SWITCH_LOG="" MANIFEST_ERROR=""
OP="" PHASE="" UNDO="" HOST_ORIG_KIND="" STARTED="" PUBLISH_TMP="" SIGNALLED="" RECOVERED=""
J_OP="" J_PHASE="" J_UNDO="" J_HOST_ORIG="" J_PID="" J_STARTED=""
LINK_T=() LINK_S=() PACKAGES=() SCAN_P=() SCAN_R=() SCAN_D=() PROBLEMS=() M_P=() M_R=() M_D=()

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }
info() { echo "==> $*"; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

usage() { sed -n '/^# Usage:/,/^#   --restow/p' "$0" | sed 's/^# \{0,1\}//'; }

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
      --restow) RESTOW=1; shift ;;
      -h | --help) usage; exit 0 ;;
      *) usage >&2; die "unknown argument: $1" ;;
    esac
  done
  if [ "$RESTOW" -eq 1 ] && [ "$MODE" != rollback ]; then die "--restow goes with --rollback"; fi
}

# A test hook: the script signals itself at a named point (_test/cutover-test.sh).
checkpoint() {
  [ "${STOW_TO_HM_TEST_SIGNAL_AT:-}" = "$1" ] || return 0
  kill -s "${STOW_TO_HM_TEST_SIGNAL:-INT}" "$$"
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
  [ -x "$DARWIN_REBUILD" ] ||
    die "nix-darwin is not active here yet ($DARWIN_REBUILD) — first switch $HOST with manageLinks = false (_docs/workstation-cutover.md)"
  find_nix
  if git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    FLAKE="$REPO/nix" IN_GIT=1 # a git+file flake: a new host file must be staged to be seen
  else
    FLAKE="path:$REPO/nix" # a tree without .git (the Tart lab rsyncs one)
  fi
  HOST_REL="nix/hosts/$HOST.nix"
  HOST_FILE="$REPO/$HOST_REL"
  MANIFEST="$STATE_DIR/$HOST.links" JOURNAL="$STATE_DIR/$HOST.journal" LOGFILE="$STATE_DIR/$HOST.log"
  HOST_ORIG="$STATE_DIR/$HOST.host.nix.orig" HM_RECORD="$STATE_DIR/$HOST.hm-links"
  CREATED="$STATE_DIR/$HOST.created" SWITCH_LOG="$STATE_DIR/$HOST.switch.log"
  check_state_paths
}

# State goes only into a real directory and real files of ours: a symlink there could redirect
# a write anywhere.
check_state_paths() {
  local p
  if [ -L "$STATE_DIR" ] || { [ -e "$STATE_DIR" ] && [ ! -d "$STATE_DIR" ]; }; then
    die "$STATE_DIR must be a real directory, not a symlink or a file — move it away"
  fi
  if [ -d "$STATE_DIR" ] && [ ! -O "$STATE_DIR" ]; then die "$STATE_DIR does not belong to $(id -un)"; fi
  for p in "$MANIFEST" "$JOURNAL" "$LOGFILE" "$HOST_ORIG" "$HM_RECORD" "$CREATED" "$SWITCH_LOG" "$HOST_FILE"; do
    if [ -L "$p" ] || { [ -e "$p" ] && [ ! -f "$p" ]; }; then
      die "$p must be a regular file, not a symlink or a directory — move it away"
    fi
  done
}

ensure_state_dir() {
  [ -d "$STATE_DIR" ] || mkdir -p -- "$STATE_DIR" || return 1
  [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ]
}

nix_eval() { "$NIX" "${NIXF[@]}" eval --raw "$@"; }

evaluate_host() {
  local out role known
  known="$(nix_eval "$FLAKE#lib.hosts" --apply "hosts: if builtins.hasAttr \"$HOST\" hosts then \"yes\" else \"no\"")" ||
    die "cannot evaluate $FLAKE#lib.hosts — see the error above"
  [ "$known" = yes ] ||
    die "$HOST is not in nix/hosts/hosts.toml — pass --host <name> (default: this Mac's LocalHostName)"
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

# A path below $HOME as recorded: relative, without empty, "." or ".." parts.
safe_rel() {
  local rest="$1" part
  case "$rest" in '' | /* | */ | *//* | *"$TAB"*) return 1 ;; esac
  while :; do
    part="${rest%%/*}"
    case "$part" in . | ..) return 1 ;; esac
    case "$rest" in */*) rest="${rest#*/}" ;; *) return 0 ;; esac
  done
}

# Every directory above ~/<rel> is a real directory or missing — nothing redirects ~/<rel>.
ancestors_real() {
  local rest="$1" anc=""
  while :; do
    case "$rest" in */*) ;; *) return 0 ;; esac
    anc="${anc:+$anc/}${rest%%/*}" rest="${rest#*/}"
    [ ! -L "$HOME/$anc" ] || return 1
    if [ -e "$HOME/$anc" ] && [ ! -d "$HOME/$anc" ]; then return 1; fi
  done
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
is_hm_link() { [ -L "$1" ] && case "$(readlink "$1")" in "$STORE"/*-home-manager-files/*) true ;; *) false ;; esac; }

# What Stow writes into a link at ~/<rel>: one ../ per directory level, then the checkout.
stow_prefix() {
  local rest="$1" prefix=""
  while :; do
    case "$rest" in */*) rest="${rest#*/}" prefix="../$prefix" ;; *) break ;; esac
  done
  printf '%s' "$prefix"
}

# A Stow link of <pkg> at ~/<rel> points at <checkout>/<pkg>/<rel>: written the way Stow writes
# it, or resolving to it. Home Manager's links point into the Nix store.
is_stow_link() { # <pkg> <rel>
  local link="$HOME/$2" dest real src
  [ -L "$link" ] || return 1
  dest="$(readlink "$link")" || return 1
  case "$dest" in "$STORE"/*) return 1 ;; esac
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

require_stow() { command -v "$STOW" >/dev/null 2>&1 || die "GNU Stow not found ('$STOW') — install it or point STOW at it"; }

# ── State files ──────────────────────────────────────────────────────────
# Replaces <dest> atomically with what <producer> prints: a unique temp file beside it, then mv.
publish() { # <dest> <checkpoint tag> <mode> <producer> [args...]
  local dest="$1" tag="$2" mode="$3" dir
  shift 3
  dir="$(dirname -- "$dest")"
  if [ -L "$dest" ] || [ -d "$dest" ]; then warn "$dest is a symlink or a directory — not writing it"; return 1; fi
  PUBLISH_TMP="$(mktemp "$dir/.${dest##*/}.XXXXXX")" || { PUBLISH_TMP=""; warn "cannot create a temporary file in $dir"; return 1; }
  if ! "$@" >"$PUBLISH_TMP" || ! chmod "$mode" "$PUBLISH_TMP"; then
    rm -f -- "$PUBLISH_TMP"
    PUBLISH_TMP=""
    return 1
  fi
  checkpoint "publish-$tag"
  if ! mv -f -- "$PUBLISH_TMP" "$dest"; then
    rm -f -- "$PUBLISH_TMP"
    PUBLISH_TMP=""
    warn "cannot replace $dest"
    return 1
  fi
  PUBLISH_TMP=""
}

record_line() { # <file> <line> — appends to a state file of ours
  if [ -L "$1" ] || [ -d "$1" ]; then warn "$1 is a symlink or a directory — not writing it"; return 1; fi
  printf '%s\n' "$2" >>"$1"
}

log_event() { # <op> <text>
  if ! ensure_state_dir || ! record_line "$LOGFILE" "$(now)$TAB$1$TAB$2"; then warn "cannot write $LOGFILE"; fi
}

journal_text() {
  printf 'op=%s\nphase=%s\nundo=%s\nhost_orig=%s\npid=%s\nstarted=%s\n' "$OP" "$PHASE" "$UNDO" "$HOST_ORIG_KIND" "$$" "$STARTED"
}

journal_write() { # <op> <phase>
  OP="$1" PHASE="$2"
  publish "$JOURNAL" journal 644 journal_text || die "cannot write the journal $JOURNAL"
}

journal_read() { # J_OP J_PHASE J_UNDO J_HOST_ORIG J_PID J_STARTED; 1 when no operation is in flight
  local key value
  J_OP="" J_PHASE="" J_UNDO="" J_HOST_ORIG="" J_PID="" J_STARTED=""
  [ -f "$JOURNAL" ] || return 1
  while IFS='=' read -r key value; do
    case "$key" in
      op) J_OP="$value" ;; phase) J_PHASE="$value" ;; undo) J_UNDO="$value" ;; host_orig) J_HOST_ORIG="$value" ;;
      pid) J_PID="$value" ;; started) J_STARTED="$value" ;;
    esac
  done <"$JOURNAL"
  case "$J_OP:$J_UNDO:$J_HOST_ORIG" in
    cutover:stow:absent | cutover:stow:saved | cutover:hm:absent | cutover:hm:saved) ;;
    rollback:stow:absent | rollback:stow:saved | rollback:hm:absent | rollback:hm:saved) ;;
    *) die "the journal $JOURNAL is damaged — check the links by hand (stow-to-hm.sh --verify), then move it away" ;;
  esac
}

# Another run that is still alive owns the journal.
check_running() {
  [ -n "$J_PID" ] && [ "$J_PID" != "$$" ] || return 0
  case "$(ps -p "$J_PID" -o command= 2>/dev/null || true)" in
    *stow-to-hm*) die "another stow-to-hm run (pid $J_PID) is working on $HOST — wait for it" ;;
  esac
}

journal_close() {
  rm -f -- "$JOURNAL" "$HOST_ORIG" "$HM_RECORD" "$CREATED"
  OP="" PHASE="" UNDO=""
}

describe_journal() { echo "an unfinished $J_OP of $HOST (phase $J_PHASE, started $J_STARTED)"; }

# The record of the Stow links: M_P/M_R/M_D. Returns 1 when there is none and 2 (MANIFEST_ERROR)
# when it is damaged.
manifest_load() {
  local line pkg rel dest extra n=0 header="" last=""
  M_P=() M_R=() M_D=() MANIFEST_ERROR=""
  [ -f "$MANIFEST" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    [ "$n" -ne 1 ] || header="$line"
    case "$line" in
      '#'*) last="$line"; continue ;;
      '') continue ;;
    esac
    last=""
    IFS="$TAB" read -r pkg rel dest extra <<<"$line"
    if [ -z "$dest" ] || [ -n "$extra" ] || ! [[ "$pkg" =~ $PKG_RE ]] || ! safe_rel "$rel"; then
      MANIFEST_ERROR="$MANIFEST is damaged (line $n: '$line') — nothing changed"
      return 2
    fi
    M_P+=("$pkg") M_R+=("$rel") M_D+=("$dest")
  done <"$MANIFEST"
  case "$header" in
    "$MANIFEST_V2"*)
      [ "$last" = "# end: ${#M_R[@]} entries" ] || {
        MANIFEST_ERROR="$MANIFEST is cut short or edited (no '# end: ${#M_R[@]} entries' line) — nothing changed"
        return 2
      }
      ;;
    '# Stow links of '*) ;; # the first version's format (written atomically, no end line)
    *) MANIFEST_ERROR="$MANIFEST is not a stow-to-hm record — nothing changed"; return 2 ;;
  esac
}

manifest_text() {
  local i=0
  echo "$MANIFEST_V2 — the Stow links of $HOST before the Stow → Home Manager cutover ($(now))."
  echo "# package<TAB>path below \$HOME<TAB>link target. Written once; _install/stow-to-hm.sh --rollback replays it exactly."
  while [ "$i" -lt "${#SCAN_R[@]}" ]; do
    printf '%s\t%s\t%s\n' "${SCAN_P[$i]}" "${SCAN_R[$i]}" "${SCAN_D[$i]}"
    i=$((i + 1))
  done
  echo "# end: ${#SCAN_R[@]} entries"
}

manifest_write() {
  local i=0
  while [ "$i" -lt "${#SCAN_R[@]}" ]; do
    safe_rel "${SCAN_R[$i]}" || die "cannot record ~/${SCAN_R[$i]} (unusual path) — move it away"
    case "${SCAN_D[$i]}" in *"$TAB"*) die "cannot record ~/${SCAN_R[$i]} (a tab in its link target)" ;; esac
    i=$((i + 1))
  done
  publish "$MANIFEST" manifest 644 manifest_text || die "cannot write $MANIFEST"
  log_event "$OP" "recorded ${#SCAN_R[@]} Stow link(s) in $MANIFEST"
}

# ── Opt-in (nix/hosts/<host>.nix) ────────────────────────────────────────
opt_in_of() { # <file> — the value of its opt-in line, "" when there is none
  [ -f "$1" ] || return 0
  { grep -E "$OPT_RE" "$1" || true; } | sed -E 's/.*manageLinks[[:space:]]*=[[:space:]]*(true|false).*/\1/' | head -n 1
}

# nix/hosts/<host>.nix with the opt-in set to <value>, on stdout.
opt_in_content() { # <true|false>
  local value="$1" n
  if [ ! -f "$HOST_FILE" ]; then
    printf '%s\n' \
      "# $HOST — per-host overrides (loaded by nix/lib/mkDarwin.nix when present)." \
      '{ host, ... }:' \
      '{' \
      '  # Stow → Home Manager cutover (_docs/workstation-cutover.md), set by _install/stow-to-hm.sh.' \
      "  home-manager.users.\${host.user}.my.dotfiles.manageLinks = $value;" \
      '}'
    return 0
  fi
  n="$(grep -cE "$OPT_RE" "$HOST_FILE" || true)"
  case "$n" in
    1)
      sed -E "s/^([^#]*my\\.dotfiles\\.manageLinks[[:space:]]*=[[:space:]]*)(true|false)([[:space:]]*;)/\\1$value\\3/" "$HOST_FILE"
      ;;
    0)
      # No opt-in line yet: add one before the module's closing brace (evaluation checks it).
      awk -v value="$value" '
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
        }' "$HOST_FILE" || {
        warn "nix/hosts/$HOST.nix has no closing '}' line — add: home-manager.sharedModules = [ { my.dotfiles.manageLinks = $value; } ];"
        return 1
      }
      ;;
    *) warn "nix/hosts/$HOST.nix sets my.dotfiles.manageLinks $n times — keep one line"; return 1 ;;
  esac
}

write_opt_in() { # <true|false>
  local created=0
  [ -f "$HOST_FILE" ] || created=1
  publish "$HOST_FILE" host-file 644 opt_in_content "$1" || return 1
  if [ "$created" -eq 1 ] && [ "$IN_GIT" -eq 1 ]; then
    git -C "$REPO" add -- "$HOST_REL" || warn "cannot stage $HOST_REL — the flake does not see it until it is staged"
  fi
  info "nix/hosts/$HOST.nix: manageLinks = $1"
}

# Before an operation changes it: a copy of nix/hosts/<host>.nix in the state directory.
save_host_orig() {
  if [ -f "$HOST_FILE" ]; then
    publish "$HOST_ORIG" host-orig 644 cat "$HOST_FILE" || die "cannot keep a copy of nix/hosts/$HOST.nix in $HOST_ORIG"
    HOST_ORIG_KIND=saved
  else
    HOST_ORIG_KIND=absent
  fi
}

# Sets the opt-in to <want>: byte for byte as before the operation when that copy says <want>
# (absent = false), else by changing only the opt-in line.
host_opt_in() { # <true|false>
  local want="$1" have
  case "$HOST_ORIG_KIND" in
    absent)
      if [ "$want" = false ]; then
        [ -f "$HOST_FILE" ] || return 0
        if [ "$IN_GIT" -eq 1 ]; then git -C "$REPO" rm --cached --quiet -- "$HOST_REL" >/dev/null 2>&1 || true; fi
        rm -f -- "$HOST_FILE" || return 1
        info "Removed nix/hosts/$HOST.nix again"
        return 0
      fi
      ;;
    saved)
      have="$(opt_in_of "$HOST_ORIG")"
      if [ -f "$HOST_ORIG" ] && [ "${have:-false}" = "$want" ]; then
        cmp -s "$HOST_ORIG" "$HOST_FILE" && return 0
        publish "$HOST_FILE" host-file 644 cat "$HOST_ORIG" || return 1
        info "nix/hosts/$HOST.nix is back as it was"
        return 0
      fi
      ;;
  esac
  have="$(opt_in_of "$HOST_FILE")"
  [ "${have:-false}" != "$want" ] || return 0
  write_opt_in "$want"
}

# The opt-in as part of an operation, proven by evaluation.
apply_opt_in() { # <true|false>
  host_opt_in "$1" || die "cannot set manageLinks = $1 in nix/hosts/$HOST.nix"
  read_links && [ "$MANAGE" = "$1" ] || die "nix/hosts/$HOST.nix does not evaluate to manageLinks = $1"
}

build_system() {
  [ "$BUILD" -eq 1 ] || return 0
  info "Building $HOST (nothing is activated yet)…"
  "$NIX" "${NIXF[@]}" build --no-link "$FLAKE#darwinConfigurations.$HOST.system" || die "the build failed"
}

confirm() {
  local answer
  [ "$YES" -eq 0 ] || return 0
  [ -t 0 ] || die "no terminal to ask on — re-run with --yes"
  printf '%s [y/N] ' "$1"
  read -r answer
  case "$answer" in [Yy]*) ;; *) die "aborted — nothing changed" ;; esac
}

# The switch needs sudo; ask before anything changes, not half way.
sudo_check() { sudo -n true 2>/dev/null || sudo -v || die "sudo failed — the switch needs it (nothing changed)"; }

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
  for p in ${PROBLEMS[@]+"${PROBLEMS[@]}"}; do echo "    - $p" >&2; done
}

switch_command() { echo "sudo -H $DARWIN_REBUILD switch --flake $FLAKE#$HOST"; }

# darwin-rebuild switch of this checkout; its exit status. The transcript stays in $SWITCH_LOG.
run_switch() {
  local log rc
  checkpoint switch
  info "$(switch_command)"
  ensure_state_dir || die "cannot use $STATE_DIR"
  log="$(mktemp "$STATE_DIR/.switch.XXXXXX")" || die "cannot create a log file in $STATE_DIR"
  set +e
  sudo -H "$DARWIN_REBUILD" switch --flake "$FLAKE#$HOST" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  set -e
  mv -f -- "$log" "$SWITCH_LOG" 2>/dev/null || rm -f -- "$log"
  return "$rc"
}

# ── Link operations ──────────────────────────────────────────────────────
# Every Home Manager link at a dotfile target.
remove_hm_links() {
  local t n=0
  for t in "${LINK_T[@]}"; do
    if is_hm_link "$HOME/$t"; then
      rm -f -- "$HOME/$t"
      n=$((n + 1))
      if [ "$n" -eq 1 ]; then checkpoint relink; fi
    fi
  done
  info "Removed $n Home Manager link(s)"
}

hm_record_text() {
  local t
  if [ -f "$HM_RECORD" ]; then cat "$HM_RECORD"; fi # an interrupted rollback recorded some already
  for t in "${LINK_T[@]}"; do
    if is_hm_link "$HOME/$t"; then printf '%s\t%s\n' "$t" "$(readlink "$HOME/$t")"; fi
  done
}

# Home Manager's links back where this rollback removed them.
restore_hm_links() {
  local t dest n=0
  [ -f "$HM_RECORD" ] || return 0
  while IFS="$TAB" read -r t dest; do
    if [ -z "$t" ] || [ -z "$dest" ] || ! safe_rel "$t"; then continue; fi
    if [ -L "$HOME/$t" ] || [ -e "$HOME/$t" ]; then continue; fi
    if ! ancestors_real "$t"; then warn "~/$t: a directory above it is not a real one — not linking it"; continue; fi
    mkdir -p -- "$(dirname -- "$HOME/$t")" && ln -s -- "$dest" "$HOME/$t" && n=$((n + 1))
  done <"$HM_RECORD"
  info "Put back $n Home Manager link(s)"
}

# The Stow links this rollback made, where they are still exactly as made.
remove_created_links() {
  local rel dest n=0
  [ -f "$CREATED" ] || return 0
  while IFS="$TAB" read -r rel dest; do
    if [ -z "$rel" ] || ! safe_rel "$rel"; then continue; fi
    if [ -L "$HOME/$rel" ] && [ "$(readlink "$HOME/$rel")" = "$dest" ]; then
      rm -f -- "$HOME/$rel" && n=$((n + 1))
    fi
  done <"$CREATED"
  info "Removed $n Stow link(s) this rollback had made"
}

# Recreates the recorded Stow links on free paths below real directories; <record>=1 notes each
# one in $CREATED first. Taken paths are left alone (check_stow_state reports them).
replay_manifest() { # <record: 0|1>
  local i=0 rel dest link n=0
  while [ "$i" -lt "${#M_R[@]}" ]; do
    rel="${M_R[$i]}" dest="${M_D[$i]}" link="$HOME/${M_R[$i]}"
    i=$((i + 1))
    ancestors_real "$rel" || continue
    if [ -L "$link" ] || [ -e "$link" ]; then continue; fi
    mkdir -p -- "$(dirname -- "$link")" || continue
    if [ "$1" -eq 1 ]; then record_line "$CREATED" "$rel$TAB$dest" || return 1; fi
    ln -s -- "$dest" "$link" || continue
    n=$((n + 1))
    if [ "$n" -eq 1 ]; then checkpoint replay; fi
  done
  info "Replayed $n recorded Stow link(s)"
}

unstow() {
  local t
  info "stow -D ${PACKAGES[*]}"
  run_stow -v -D "${PACKAGES[@]}" || die "stow -D failed"
  checkpoint unstow
  scan
  if [ "${#SCAN_R[@]}" -gt 0 ]; then
    info "Removing ${#SCAN_R[@]} Stow link(s) that stow -D skips (ignore lists, older Stow runs)"
    for t in "${SCAN_R[@]}"; do rm -f -- "$HOME/$t"; done
    scan
  fi
  if [ "${#SCAN_R[@]}" -gt 0 ]; then
    PROBLEMS=()
    for t in "${SCAN_R[@]}"; do PROBLEMS+=("~/$t is still a Stow link"); done
    print_problems
    die "the Stow links did not all go"
  fi
}

# `stow` for the recorded packages after the replay (new files since the cutover); the links it
# adds are noted in $CREATED.
restow() {
  local out i=0 before=() pkgs=()
  for out in ${M_P[@]+"${M_P[@]}"}; do contains "$out" ${pkgs[@]+"${pkgs[@]}"} || pkgs+=("$out"); done
  [ "${#pkgs[@]}" -gt 0 ] || pkgs=("${PACKAGES[@]}")
  scan
  before=(${SCAN_R[@]+"${SCAN_R[@]}"})
  if ! out="$(run_stow -n "${pkgs[@]}" 2>&1)"; then
    printf '%s\n' "$out" >&2
    die "stow refused (above) — --restow cannot add the new files"
  fi
  info "stow ${pkgs[*]}"
  run_stow -v "${pkgs[@]}" || die "stow failed"
  scan
  while [ "$i" -lt "${#SCAN_R[@]}" ]; do
    contains "${SCAN_R[$i]}" ${before[@]+"${before[@]}"} || record_line "$CREATED" "${SCAN_R[$i]}$TAB${SCAN_D[$i]}" || true
    i=$((i + 1))
  done
}

# ── Checks ───────────────────────────────────────────────────────────────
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

# Before the rollback touches anything: every recorded path and the directories above it must
# stay inside $HOME — real directories or missing (or Home Manager's dotfile links, which go
# first) — and the path itself free, recorded already, or a dotfile link of Home Manager.
check_replay_paths() {
  local i=0 rel dest anc rest below_hm
  PROBLEMS=()
  if [ -L "$HOME" ] || [ ! -d "$HOME" ]; then PROBLEMS+=("\$HOME ($HOME) is not a real directory"); fi
  while [ "$i" -lt "${#M_R[@]}" ]; do
    rel="${M_R[$i]}" dest="${M_D[$i]}"
    i=$((i + 1))
    anc="" rest="$rel" below_hm=0
    while :; do
      case "$rest" in */*) ;; *) break ;; esac
      anc="${anc:+$anc/}${rest%%/*}" rest="${rest#*/}"
      if [ -L "$HOME/$anc" ]; then
        if is_hm_link "$HOME/$anc" && contains "$anc" "${LINK_T[@]}"; then below_hm=1; break; fi
        PROBLEMS+=("~/$rel: the directory ~/$anc above it is a symlink to $(readlink "$HOME/$anc") — move it away")
        below_hm=2
        break
      elif [ -e "$HOME/$anc" ] && [ ! -d "$HOME/$anc" ]; then
        PROBLEMS+=("~/$rel: ~/$anc above it is not a directory — move it away")
        below_hm=2
        break
      fi
    done
    [ "$below_hm" -eq 0 ] || continue
    if [ -L "$HOME/$rel" ]; then
      [ "$(readlink "$HOME/$rel")" != "$dest" ] || continue
      if is_hm_link "$HOME/$rel" && contains "$rel" "${LINK_T[@]}"; then continue; fi
      PROBLEMS+=("~/$rel links to $(readlink "$HOME/$rel"), the record to $dest — move it away")
    elif [ -e "$HOME/$rel" ]; then
      PROBLEMS+=("~/$rel exists — its recorded Stow link cannot go back; move it away")
    fi
  done
  [ "${#PROBLEMS[@]}" -eq 0 ]
}

# Home Manager owns every dotfile link (and, unless <stray-ok>, Stow none); PROBLEMS otherwise.
check_hm_state() { # [stray-ok]
  local i=0 t s link real src stray
  PROBLEMS=()
  while [ "$i" -lt "${#LINK_T[@]}" ]; do
    t="${LINK_T[$i]}" s="${LINK_S[$i]}" link="$HOME/${LINK_T[$i]}"
    i=$((i + 1))
    if [ -e "$link.hm-backup" ] || [ -L "$link.hm-backup" ]; then PROBLEMS+=("~/$t.hm-backup exists"); fi
    if ! is_hm_link "$link"; then
      PROBLEMS+=("~/$t is not Home Manager's link ($(readlink "$link" 2>/dev/null || echo 'no symlink'))")
      continue
    fi
    real="$(realpath "$link" 2>/dev/null || true)" src="$(realpath "$DOTFILES/$s" 2>/dev/null || true)"
    if [ -z "$real" ] || [ "$real" != "$src" ]; then PROBLEMS+=("~/$t does not resolve to $DOTFILES/$s"); fi
  done
  scan
  i=0
  while [ "${1:-}" != stray-ok ] && [ "$i" -lt "${#SCAN_R[@]}" ]; do
    PROBLEMS+=("~/${SCAN_R[$i]} is still a Stow link (${SCAN_D[$i]})")
    i=$((i + 1))
  done
  stray="$(find "$DOTFILES" -path "$DOTFILES/.git" -prune -o -type l -lname "$STORE/*" \
    ! -name result ! -name 'result-*' -print 2>/dev/null | head -n 5 || true)"
  [ -z "$stray" ] || PROBLEMS+=("symlinks inside the checkout point into the Nix store: $(echo "$stray" | tr '\n' ' ')")
  [ "${#PROBLEMS[@]}" -eq 0 ]
}

# Stow owns the dotfile links: no Home Manager link left, every recorded link exactly as recorded.
check_stow_state() {
  local i=0 t rel dest
  PROBLEMS=()
  for t in "${LINK_T[@]}"; do
    if is_hm_link "$HOME/$t"; then PROBLEMS+=("~/$t is still Home Manager's link"); fi
  done
  while [ "$i" -lt "${#M_R[@]}" ]; do
    rel="${M_R[$i]}" dest="${M_D[$i]}"
    i=$((i + 1))
    if ! ancestors_real "$rel"; then
      PROBLEMS+=("~/$rel: a directory above it is not a real one (recorded: $dest)")
    elif [ ! -L "$HOME/$rel" ]; then
      PROBLEMS+=("~/$rel is missing (recorded: $dest)")
    elif [ "$(readlink "$HOME/$rel")" != "$dest" ]; then
      PROBLEMS+=("~/$rel links to $(readlink "$HOME/$rel"), recorded: $dest")
    fi
  done
  [ "${#PROBLEMS[@]}" -eq 0 ]
}

# ── Recovery ─────────────────────────────────────────────────────────────
# Back to Stow without a switch: Home Manager's links go, the recorded Stow links come back,
# manageLinks = false.
undo_cutover() {
  local mstat=0 phase="$PHASE"
  warn "the ${OP:-cutover} did not finish — putting the Stow links and nix/hosts/$HOST.nix back"
  remove_hm_links
  manifest_load || mstat=$?
  if [ "$mstat" -eq 0 ]; then replay_manifest 0; elif [ "$mstat" -eq 2 ]; then warn "$MANIFEST_ERROR"; fi
  host_opt_in false || warn "could not set manageLinks = false in nix/hosts/$HOST.nix"
  if check_stow_state && read_links && [ "$MANAGE" = false ]; then
    log_event "${OP:-cutover}" "undone"
    journal_close
    info "Back as before: Stow links the dotfiles of $HOST (manageLinks = false)."
    if [ "$phase" = switch ]; then
      echo "    The failed switch left a newer system generation; switch again once its cause is fixed:"
      echo "    $(switch_command)"
    fi
    return 0
  fi
  echo "ERROR: could not put everything back:" >&2
  print_problems
  echo "The journal stays ($JOURNAL). Settle it: $0 --rollback --host $HOST (Stow) or $0 --host $HOST (Home Manager)" >&2
  return 1
}

# Back to Home Manager without a switch: the Stow links this rollback made go, the recorded Home
# Manager links come back, manageLinks = true.
undo_rollback() {
  warn "the ${OP:-rollback} did not finish — putting Home Manager's links and nix/hosts/$HOST.nix back"
  remove_created_links
  restore_hm_links
  host_opt_in true || warn "could not set manageLinks = true in nix/hosts/$HOST.nix"
  # Stow links that were there before (strays of a rerun) may stay; the dotfile links must be HM's.
  if check_hm_state stray-ok && read_links && [ "$MANAGE" = true ]; then
    log_event "${OP:-rollback}" "undone"
    journal_close
    info "Back as before: Home Manager links the dotfiles of $HOST (manageLinks = true)."
    return 0
  fi
  echo "ERROR: could not put everything back:" >&2
  print_problems
  echo "The journal stays ($JOURNAL). Settle it: $0 --host $HOST (Home Manager) or $0 --rollback --host $HOST (Stow)" >&2
  return 1
}

# After the cutover's switch (any outcome): keep the result when it verifies, else go back.
settle_cutover() { # <switch exit status>
  local rc="$1"
  if check_hm_state; then
    log_event cutover "complete$([ "$rc" -eq 0 ] || echo " (darwin-rebuild switch exit $rc)")"
    journal_close
    if [ "$rc" -ne 0 ]; then
      warn "darwin-rebuild switch failed (exit $rc; transcript: $SWITCH_LOG) after Home Manager had linked every dotfile path"
      echo "The cutover itself is complete (verified). Fix the switch, then switch again: $(switch_command)" >&2
      return 1
    fi
    return 0
  fi
  echo "ERROR: after the switch (exit $rc; transcript: $SWITCH_LOG) Home Manager does not own every dotfile link:" >&2
  print_problems
  undo_to_start || true
  return 1
}

# After the rollback's switch (any outcome): Stow's links are already back; go back only when
# they do not verify.
settle_rollback() { # <switch exit status>
  local rc="$1"
  if check_stow_state; then
    log_event rollback "complete$([ "$rc" -eq 0 ] || echo " (darwin-rebuild switch exit $rc)")"
    journal_close
    if [ "$rc" -ne 0 ]; then
      warn "darwin-rebuild switch failed (exit $rc; transcript: $SWITCH_LOG)"
      echo "Stow links the dotfiles again all the same (verified): the switch only drops Home Manager's" >&2
      echo "record of them. Fix the switch, then switch again: $(switch_command)" >&2
      return 1
    fi
    return 0
  fi
  echo "ERROR: after the switch (exit $rc) the recorded Stow links are not all in place:" >&2
  print_problems
  undo_to_start || true
  return 1
}

# Back to the side the host was on before the operation (the journal keeps it across runs).
# Once it has run to the end — put back or not — the exit trap does not try again.
undo_to_start() {
  local rc=0
  if [ "$UNDO" = hm ]; then undo_rollback || rc=$?; else undo_cutover || rc=$?; fi
  RECOVERED=1
  return "$rc"
}

on_signal() {
  SIGNALLED="$1"
  exit 130
}

# A failure or a signal while an operation is in flight: put things back (or keep a switched
# result that verifies). The journal stays when that fails too.
on_exit() {
  local rc=$?
  trap '' INT TERM HUP
  trap - EXIT
  set +e
  if [ -n "$PUBLISH_TMP" ]; then rm -f -- "$PUBLISH_TMP"; fi
  if [ -n "$OP" ] && [ -z "$RECOVERED" ]; then
    [ -z "$SIGNALLED" ] || warn "interrupted (SIG$SIGNALLED)"
    case "$OP:$PHASE" in
      cutover:switch) settle_cutover "$rc" ;;
      rollback:switch) settle_rollback "$rc" ;;
      *) undo_to_start ;;
    esac
    [ "$rc" -ne 0 ] || rc=1
  fi
  exit "$rc"
}

# The side the host is on now: hm when Home Manager owns dotfile links and Stow none, stow when
# it is the other way round, else what the host file says. (Run in $(…): scans in a subshell.)
current_side() {
  local hm
  hm="$(hm_link_count)"
  scan
  if [ "$hm" -gt 0 ] && [ "${#SCAN_R[@]}" -eq 0 ]; then echo hm
  elif [ "$hm" -eq 0 ] && [ "${#SCAN_R[@]}" -gt 0 ]; then echo stow
  elif [ "$MANAGE" = true ]; then echo hm
  else echo stow
  fi
}

# Starts the journal. A failure goes back to the side the host was on before (UNDO); an
# earlier, unfinished operation keeps its side and its copy of the host file — the state from
# before it.
begin_operation() { # <op>
  ensure_state_dir || die "cannot use $STATE_DIR"
  if journal_read; then
    UNDO="$J_UNDO" HOST_ORIG_KIND="$J_HOST_ORIG" STARTED="$J_STARTED"
    if [ "$HOST_ORIG_KIND" = saved ] && [ ! -f "$HOST_ORIG" ]; then HOST_ORIG_KIND=""; fi
    log_event "$1" "start (pid $$), taking over $(describe_journal)"
  else
    UNDO="$(current_side)"
    STARTED="$(now)"
    save_host_orig
    log_event "$1" "start (pid $$)"
  fi
  [ -n "$HOST_ORIG_KIND" ] || HOST_ORIG_KIND=absent
  journal_write "$1" prepare
}

# ── Cutover ──────────────────────────────────────────────────────────────
cmd_cutover() {
  local t i new=() gone=() strays=() opt taken="" mstat=0 record=new rc=0 archive=""
  setup_links
  if journal_read; then taken="$J_OP"; check_running; fi
  manifest_load || mstat=$?
  [ "$mstat" -ne 2 ] || die "$MANIFEST_ERROR"
  scan
  opt="$(opt_in_of "$HOST_FILE")"
  if [ -z "$taken" ] && [ "$MANAGE" = true ] && [ "${#SCAN_R[@]}" -eq 0 ] && check_hm_state; then
    info "$HOST already hands its dotfile links to Home Manager (manageLinks = true; verified)."
    return 0
  fi
  scan
  if ! check_targets before; then
    echo "ERROR: Home Manager cannot take over these paths — nothing changed:" >&2
    print_problems
    exit 1
  fi
  # The record is written once per cycle. A new cycle starts only from a clean Stow home that
  # still matches the old record — never from a rerun, an unfinished operation or a damaged home.
  if [ "$mstat" -eq 0 ]; then
    record=keep
    if [ -z "$taken" ] && [ "$MANAGE" = false ] && [ "${#SCAN_R[@]}" -gt 0 ] && check_stow_state; then
      record=archive archive="$MANIFEST.$(date -u +%Y%m%dT%H%M%SZ)"
    fi
    scan
    if [ "$record" = keep ]; then
      i=0
      while [ "$i" -lt "${#SCAN_R[@]}" ]; do
        contains "${SCAN_R[$i]}" ${M_R[@]+"${M_R[@]}"} || strays+=("${SCAN_R[$i]}")
        i=$((i + 1))
      done
    fi
  fi
  for t in "${LINK_T[@]}"; do
    overlaps "$t" ${SCAN_R[@]+"${SCAN_R[@]}"} || is_hm_link "$HOME/$t" || new+=("$t")
  done
  for t in ${SCAN_R[@]+"${SCAN_R[@]}"}; do overlaps "$t" "${LINK_T[@]}" || gone+=("$t"); done

  info "Stow → Home Manager on $HOST (user $HOST_USER, checkout $DOTFILES)"
  [ -z "$taken" ] || echo "    Takes over:          $(describe_journal)"
  echo "    Home Manager links:  ${#LINK_T[@]} (${#new[@]} of them new)"
  echo "    stow -D:             ${PACKAGES[*]}"
  case "$record" in
    new) echo "    Stow links found:    ${#SCAN_R[@]} — recorded in $MANIFEST for --rollback" ;;
    archive) echo "    Stow links found:    ${#SCAN_R[@]} — recorded anew in $MANIFEST (the last cycle's record → ${archive##*/})" ;;
    keep) echo "    Stow links found:    ${#SCAN_R[@]} — the record $MANIFEST (${#M_R[@]} links) stays as it is" ;;
  esac
  echo "    nix/hosts/$HOST.nix: manageLinks ${opt:-unset} → true"
  echo "    Switch:              $(switch_command)"
  list "Gone afterwards (no Home Manager counterpart; --rollback restores the recorded ones):" ${gone[@]+"${gone[@]}"}
  list "Not in the record (stray links of a later Stow run; removed and logged, not restored):" ${strays[@]+"${strays[@]}"}
  list "New (Stow links nothing there):" ${new[@]+"${new[@]}"}
  if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; return 0; fi
  confirm "Hand the dotfile links of $HOST to Home Manager and switch?"
  require_stow
  sudo_check

  begin_operation cutover
  apply_opt_in true
  build_system
  case "$record" in
    archive)
      if [ -e "$archive" ] || [ -L "$archive" ]; then die "$archive exists already — move it away"; fi
      mv -- "$MANIFEST" "$archive" || die "cannot archive $MANIFEST"
      log_event cutover "archived the last cycle's record as $archive"
      manifest_write
      ;;
    new) manifest_write ;;
    keep)
      for t in ${strays[@]+"${strays[@]}"}; do log_event cutover "stray Stow link ~/$t -> $(readlink "$HOME/$t") (not in the record; removed)"; done
      ;;
  esac
  journal_write cutover unstow
  unstow
  if ! check_targets after; then
    echo "ERROR: the home directory is not ready for Home Manager:" >&2
    print_problems
    exit 1
  fi
  journal_write cutover switch
  run_switch || rc=$?
  settle_cutover "$rc" || exit 1

  info "Home Manager links all ${#LINK_T[@]} dotfile paths of $HOST into $DOTFILES (switched and verified)."
  echo
  echo "Open a new terminal. Back to Stow at any time: just hm-to-stow (replays $MANIFEST exactly)."
  if [ "$IN_GIT" -eq 1 ]; then
    cat <<EOF
Commit the opt-in, so other checkouts and worktrees switch with it:

    git -C $REPO add $HOST_REL && git -C $REPO commit -m "🔧 chore(nix): hand $HOST's dotfile links to Home Manager"
EOF
  fi
}

# ── Rollback ─────────────────────────────────────────────────────────────
cmd_rollback() {
  local opt taken="" mstat=0 rc=0
  setup_links
  if journal_read; then taken="$J_OP"; check_running; fi
  manifest_load || mstat=$?
  [ "$mstat" -ne 2 ] || die "$MANIFEST_ERROR"
  opt="$(opt_in_of "$HOST_FILE")"
  if [ "$mstat" -ne 0 ]; then
    # A cutover killed before it recorded anything changed the host file only.
    if [ "$taken" = cutover ] && [ "$J_PHASE" = prepare ]; then
      info "Taking over $(describe_journal): it changed only nix/hosts/$HOST.nix — putting it back"
      if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; return 0; fi
      confirm "Put nix/hosts/$HOST.nix back?"
      OP=cutover PHASE=prepare UNDO="$J_UNDO" HOST_ORIG_KIND="$J_HOST_ORIG"
      [ "$HOST_ORIG_KIND" != saved ] || [ -f "$HOST_ORIG" ] || HOST_ORIG_KIND=""
      undo_to_start || exit 1
      return 0
    fi
    [ "$RESTOW" -eq 1 ] ||
      die "no record of the Stow links in $MANIFEST — nothing to replay (--restow lets Stow recreate the links from the packages instead)"
  fi
  if [ -z "$taken" ] && [ "$MANAGE" = false ] && [ "$mstat" -eq 0 ] && check_stow_state; then
    info "Stow already links the dotfiles of $HOST: all ${#M_R[@]} recorded links in place (manageLinks = false)."
    return 0
  fi
  if ! check_replay_paths; then
    echo "ERROR: the recorded Stow links cannot go back — nothing changed:" >&2
    print_problems
    exit 1
  fi
  [ "$RESTOW" -eq 0 ] || require_stow

  info "Home Manager → Stow on $HOST (user $HOST_USER, checkout $DOTFILES)"
  [ -z "$taken" ] || echo "    Takes over:          $(describe_journal)"
  echo "    Home Manager links:  $(hm_link_count) of ${#LINK_T[@]} in place — removed"
  if [ "$mstat" -eq 0 ]; then
    echo "    Stow links:          ${#M_R[@]} replayed exactly from $MANIFEST$([ "$RESTOW" -eq 0 ] || echo ', then stow')"
  else
    echo "    Stow links:          nothing recorded — stow ${PACKAGES[*]}"
  fi
  echo "    nix/hosts/$HOST.nix: manageLinks ${opt:-unset} → false"
  echo "    Switch:              $(switch_command)"
  if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; return 0; fi
  confirm "Hand the dotfile links of $HOST back to Stow and switch?"
  sudo_check

  begin_operation rollback
  apply_opt_in false
  build_system
  journal_write rollback relink
  publish "$HM_RECORD" hm-record 644 hm_record_text || die "cannot record Home Manager's links in $HM_RECORD"
  remove_hm_links
  replay_manifest 1 || die "cannot note the replayed links in $CREATED"
  if ! check_stow_state; then
    echo "ERROR: the replay is incomplete:" >&2
    print_problems
    exit 1
  fi
  [ "$RESTOW" -eq 0 ] || restow
  journal_write rollback switch
  run_switch || rc=$?
  settle_rollback "$rc" || exit 1

  if [ "$mstat" -eq 0 ]; then
    info "Stow links the dotfiles of $HOST again: all ${#M_R[@]} recorded links in place (switched and verified)."
  else
    info "Stow links the dotfiles of $HOST again (switched)."
  fi
  echo "Commit nix/hosts/$HOST.nix if the cutover was committed."
}

# ── Verify ───────────────────────────────────────────────────────────────
cmd_verify() {
  local mstat=0 hm
  setup_links
  PROBLEMS=()
  if journal_read; then
    PROBLEMS+=("$(describe_journal) — finish it (just stow-to-hm) or undo it (just hm-to-stow)")
  else
    manifest_load || mstat=$?
    if [ "$mstat" -eq 2 ]; then
      PROBLEMS+=("$MANIFEST_ERROR")
    elif [ "$MANAGE" != true ]; then
      if check_stow_state; then
        scan
        if [ "$mstat" -eq 0 ]; then
          info "OK: Stow links the dotfiles of $HOST (${#SCAN_R[@]} Stow links, all ${#M_R[@]} recorded ones in place; manageLinks = false)"
        else
          info "OK: Stow links the dotfiles of $HOST (${#SCAN_R[@]} Stow links; manageLinks = false)"
        fi
        return 0
      fi
      hm="$(hm_link_count)"
      [ "$hm" -eq 0 ] || PROBLEMS+=("manageLinks is false, yet $hm dotfile link(s) are Home Manager's — just hm-to-stow")
    elif check_hm_state; then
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
  trap 'on_signal INT' INT
  trap 'on_signal TERM' TERM
  trap 'on_signal HUP' HUP
  preflight
  evaluate_host
  case "$MODE" in
    cutover) cmd_cutover ;;
    rollback) cmd_rollback ;;
    verify) cmd_verify ;;
  esac
}

main "$@"
