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
# An operation is complete only when this run's darwin-rebuild switch exited 0, its links verify
# and /run/current-system is the system it built — a system that was active already proves
# nothing. Until then its journal stays ("switch pending") and the next run switches again.
#
# State in ~/.local/state/stow-to-hm/ (never through symlinks; written via temp file + mv):
#   run.lock        one run at a time per home directory: a kernel lock (flock(2), taken through
#                   lockf(1)'s descriptor form) on this empty file, which stays. The run opens it
#                   on fd 9 and every process it starts shares that lock — the switch's processes
#                   too, so a killed script keeps it until its activation has exited; the kernel
#                   drops it with the last holder. Taken before any state is read; never stale.
#   <host>.links    the Stow links before the cutover — each a link or a fold (a directory Stow
#                   linked whole). Written once per cutover → rollback cycle, never overwritten (a
#                   new cycle archives it first); the rollback replays it exactly, and --verify
#                   checks it while Stow owns the links.
#   <host>.log      what every run did (append-only), including stray links a rerun removed.
#   <host>.journal  exists only while an operation runs or its switch is pending. A killed run
#                   leaves it behind: the next run finishes that operation, the other direction
#                   undoes it; --verify fails meanwhile.
#
# The copy-based configs (claude settings.json, clauth profiles.toml, t3 overlays) are never
# linked or unlinked. Env: STOW (the stow command, default `stow`). Test hooks
# (_test/cutover-test.sh): DARWIN_REBUILD, NIX_STORE_DIR, STOW_TO_HM_CURRENT_SYSTEM (default
# /run/current-system), STOW_TO_HM_TEST_SIGNAL_AT=<checkpoint> with
# STOW_TO_HM_TEST_SIGNAL=INT|KILL|STOP (the script signals itself there). Written for /bin/bash 3.2.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
NIXF=(--extra-experimental-features 'nix-command flakes')
NAME_RE='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
PKG_RE='^[A-Za-z0-9._-]+$'
TAB="$(printf '\t')"
STOW="${STOW:-stow}"
DARWIN_REBUILD="${DARWIN_REBUILD:-/run/current-system/sw/bin/darwin-rebuild}"
STORE="${NIX_STORE_DIR:-/nix/store}"
# nix-darwin points it at the system its activation finished (the last step of `activate`).
CURRENT_SYSTEM="${STOW_TO_HM_CURRENT_SYSTEM:-/run/current-system}"
# Fixed per home, never from XDG_STATE_HOME: a second run with another value would take a
# different lock and journal and could run over a pending switch.
STATE_DIR="$HOME/.local/state/stow-to-hm"
# Unstowed as well, although Home Manager links nothing of it: claude's only Stow link is the
# accidental ~/mcp-servers.json (_install/claude.sh merges that file from the checkout).
EXTRA_PACKAGES=(claude)
# Copy-based packages: nothing may link them (claude/AGENTS.md, clauth/AGENTS.md, t3/AGENTS.md).
FORBIDDEN_PACKAGES=(clauth t3)
FORBIDDEN_SOURCE="claude/.claude/settings.json"
# The opt-in line in nix/hosts/<host>.nix (pikachu.nix ships it as false).
OPT_RE='^[^#]*my\.dotfiles\.manageLinks[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*;'
MANIFEST_V2='# stow-to-hm manifest v2'
MANIFEST_V3='# stow-to-hm manifest v3'

MODE=cutover HOST="" DRY_RUN=0 YES=0 BUILD=1 RESTOW=0
NIX="" FLAKE="" IN_GIT=0 HOST_USER="" DOTFILES="" DOTFILES_REL="" MANAGE="" HOST_REL="" HOST_FILE=""
MANIFEST="" JOURNAL="" LOGFILE="" HOST_ORIG="" HM_RECORD="" CREATED="" SWITCH_LOG="" MANIFEST_ERROR=""
OP="" PHASE="" UNDO="" HOST_ORIG_KIND="" STARTED="" BEFORE="" PUBLISH_TMP="" SIGNALLED="" RECOVERED=""
LOCK="" LOCKED=0 SYSTEM_OUT="" SWITCH_RC=""
J_OP="" J_PHASE="" J_UNDO="" J_HOST_ORIG="" J_STARTED="" J_BEFORE=""
LINK_TARGET="" LINK_T=() LINK_S=() PACKAGES=() SCAN_P=() SCAN_R=() SCAN_D=() SCAN_K=() PROBLEMS=() M_P=() M_R=() M_D=() M_K=()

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
  CREATED="$STATE_DIR/$HOST.created" SWITCH_LOG="$STATE_DIR/$HOST.switch.log" LOCK="$STATE_DIR/run.lock"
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
  for p in "$LOCK" "$MANIFEST" "$JOURNAL" "$LOGFILE" "$HOST_ORIG" "$HM_RECORD" "$CREATED" "$SWITCH_LOG" "$HOST_FILE"; do
    if [ -L "$p" ] || { [ -e "$p" ] && [ ! -f "$p" ]; }; then
      die "$p must be a regular file, not a symlink or a directory — move it away"
    fi
  done
}

ensure_state_dir() {
  [ -d "$STATE_DIR" ] || mkdir -p -- "$STATE_DIR" || return 1
  [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ]
}

nix_eval() { "$NIX" "${NIXF[@]}" eval --raw "$@" 9>&-; }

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

# Text a state file keeps exactly: no control character. A newline or a tab would break its lines
# and columns, and the others need not come back intact through bash 3.2's read.
plain() { case "$1" in *[[:cntrl:]]*) return 1 ;; esac; }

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
# and collects its links in SCAN_P/SCAN_R/SCAN_D/SCAN_K (package, path below $HOME, link target,
# kind: "fold" when Stow linked a directory of the package whole, else "link"). Unlike `stow -D`
# it ignores the ignore lists, so it also finds links an older Stow run made.
# A link target byte for byte: `readlink -n` (BSD and GNU) adds no newline, and the x keeps the
# command substitution from stripping newlines that belong to the target. macOS's plain readlink is
# ambiguous here: it adds a newline only when the target does not already end in one.
# Sets LINK_TARGET (a variable: a caller's $(...) would strip trailing newlines again).
exact_readlink() {
  local t
  t="$(readlink -n -- "$1" && printf x)" || return 1
  LINK_TARGET="${t%x}"
}

scan_dir() { # <pkg> <dir below the package, "" for its root>
  local pkg="$1" dir="$2" base item name rel
  base="$DOTFILES/$pkg${dir:+/$dir}"
  for item in "$base"/* "$base"/.[!.]* "$base"/..?*; do
    [ -e "$item" ] || [ -L "$item" ] || continue
    name="${item##*/}"
    case "$name" in .git | .stow-local-ignore) continue ;; esac
    rel="${dir:+$dir/}$name"
    if is_stow_link "$pkg" "$rel"; then
      exact_readlink "$HOME/$rel" || LINK_TARGET=""
      SCAN_P+=("$pkg") SCAN_R+=("$rel") SCAN_D+=("$LINK_TARGET")
      if [ -d "$item" ] && [ ! -L "$item" ]; then SCAN_K+=("fold"); else SCAN_K+=("link"); fi
    elif [ -d "$item" ] && [ ! -L "$item" ] && [ -d "$HOME/$rel" ] && [ ! -L "$HOME/$rel" ]; then
      scan_dir "$pkg" "$rel"
    fi
  done
}

scan() {
  local pkg
  SCAN_P=() SCAN_R=() SCAN_D=() SCAN_K=()
  for pkg in "${PACKAGES[@]}"; do scan_dir "$pkg" ""; done
}

# Whether a dotfile target lies below ~/<rel>.
targets_below() { # <rel>
  local t
  for t in "${LINK_T[@]}"; do case "$t" in "$1"/*) return 0 ;; esac; done
  return 1
}

# A recorded Stow fold whose path Home Manager turned into a real directory (it links dotfile
# targets below it). That directory may give way to the fold again once Home Manager's links are
# gone: collects in PROBLEMS whatever else is in it — a file an app wrote, a symlink Home Manager
# did not make, a directory off the targets' paths.
check_fold_dir() { # <pkg> <fold> <dir: the fold or a directory below it>
  local item name sub
  for item in "$HOME/$3"/* "$HOME/$3"/.[!.]* "$HOME/$3"/..?*; do
    [ -e "$item" ] || [ -L "$item" ] || continue
    name="${item##*/}" sub="$3/$name"
    if [ -L "$item" ] && is_hm_link "$item" && contains "$sub" "${LINK_T[@]}"; then
      continue
    elif [ -d "$item" ] && [ ! -L "$item" ] && targets_below "$sub"; then
      check_fold_dir "$1" "$2" "$sub"
    else
      PROBLEMS+=("~/$sub is not one of Home Manager's links, but the Stow fold ~/$2 replaces its directory — move it into $DOTFILES/$1/$sub (where it lives with the fold) or away")
    fi
  done
}

# Removes the directories Home Manager made in place of the Stow fold ~/<fold> once its links are
# gone: from each dotfile target below the fold up to the fold itself, rmdir only — a directory
# that still holds anything stays (and the check after the replay names it).
clear_fold_dir() { # <fold>
  local t d
  for t in "${LINK_T[@]}"; do
    case "$t" in "$1"/*) ;; *) continue ;; esac
    d="${t%/*}"
    while :; do
      if [ -d "$HOME/$d" ] && [ ! -L "$HOME/$d" ]; then rmdir -- "$HOME/$d" 2>/dev/null || break; fi
      [ "$d" != "$1" ] || break
      d="${d%/*}"
    done
  done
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

# ── Lock: one run at a time per home directory ───────────────────────────
# A kernel lock — flock(2) — on the open file of $LOCK, which this script holds on fd 9 and every
# process it starts inherits: the kernel releases it only when the last of them has closed it.
# A killed run therefore leaves no lock behind, a reused pid means nothing, and the switch keeps
# it — tee holds it, and sudo while it waits for darwin-rebuild — until its activation has exited.
# Nothing here reads a pid to decide anything.

# flock(2) on fd 9 without waiting: 0 taken, 75 (EX_TEMPFAIL) held elsewhere, else an error.
# lockf(1)'s descriptor form locks the open file it shares with this shell and exits; where lockf
# lacks that form (an older macOS), the system Perl takes the same lock.
lock_fd() {
  local rc=0
  if command -v lockf >/dev/null 2>&1; then
    lockf -s -t 0 9 || rc=$?
    case "$rc" in 0 | 75) return "$rc" ;; esac
  fi
  rc=0
  perl -e 'use Fcntl qw(:flock); open(my $fh, "+<&=", 9) or exit 71;
    exit(flock($fh, LOCK_EX | LOCK_NB) ? 0 : ($!{EWOULDBLOCK} ? 75 : 71))' || rc=$?
  return "$rc"
}

# <create> 1 (an operation): opens the lock file, creating it. 0 (--verify, --dry-run: they write
# nothing): only a lock file that exists — without one no run of this script can be working.
lock_take() { # <create: 0|1>
  local rc=0 holders
  if [ "$1" -eq 0 ] && [ ! -e "$LOCK" ] && [ ! -L "$LOCK" ]; then return 0; fi
  if [ -L "$LOCK" ] || { [ -e "$LOCK" ] && [ ! -f "$LOCK" ]; }; then
    die "$LOCK must be a regular file, not a symlink or a directory — move it away"
  fi
  exec 9<>"$LOCK" || die "cannot open the lock $LOCK"
  checkpoint lock
  lock_fd || rc=$?
  case "$rc" in
    0)
      LOCKED=1
      checkpoint locked
      ;;
    75)
      exec 9>&-
      # Who holds it, for the message only: every process that has the file open.
      holders="$(lsof -t -- "$LOCK" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//; s/ /, /g' || true)"
      die "another stow-to-hm run${holders:+ (pid $holders)} is working on this home directory — wait for it, and any switch it started, to finish (nothing changed)"
      ;;
    *)
      exec 9>&-
      die "cannot lock $LOCK (exit $rc)"
      ;;
  esac
}

lock_release() {
  [ "$LOCKED" -eq 1 ] || return 0
  LOCKED=0
  exec 9>&-
}

journal_text() {
  printf 'op=%s\nphase=%s\nundo=%s\nhost_orig=%s\nstarted=%s\nbefore=%s\n' \
    "$OP" "$PHASE" "$UNDO" "$HOST_ORIG_KIND" "$STARTED" "$BEFORE"
}

journal_write() { # <op> <phase>
  OP="$1" PHASE="$2"
  publish "$JOURNAL" journal 644 journal_text || die "cannot write the journal $JOURNAL"
}

# J_OP J_PHASE J_UNDO J_HOST_ORIG J_STARTED J_BEFORE (the system that was active when the first
# operation started; empty in a journal of an older version); 1 when there is none. The lock, not
# the journal, tells whether a run is working: holding it, this run is the only one.
journal_read() {
  local key value
  J_OP="" J_PHASE="" J_UNDO="" J_HOST_ORIG="" J_STARTED="" J_BEFORE=""
  [ -f "$JOURNAL" ] || return 1
  while IFS='=' read -r key value; do
    case "$key" in
      op) J_OP="$value" ;; phase) J_PHASE="$value" ;; undo) J_UNDO="$value" ;; host_orig) J_HOST_ORIG="$value" ;;
      started) J_STARTED="$value" ;; before) J_BEFORE="$value" ;;
    esac
  done <"$JOURNAL"
  case "$J_OP:$J_UNDO:$J_HOST_ORIG" in
    cutover:stow:absent | cutover:stow:saved | cutover:hm:absent | cutover:hm:saved) ;;
    rollback:stow:absent | rollback:stow:saved | rollback:hm:absent | rollback:hm:saved) ;;
    *) die "the journal $JOURNAL is damaged — check the links by hand (stow-to-hm.sh --verify), then move it away" ;;
  esac
  case "$J_BEFORE" in '' | /*) ;; *) die "the journal $JOURNAL is damaged (before=$J_BEFORE) — move it away" ;; esac
}

journal_close() {
  rm -f -- "$JOURNAL" "$HOST_ORIG" "$HM_RECORD" "$CREATED"
  OP="" PHASE="" UNDO=""
}

describe_journal() {
  if [ "$J_PHASE" = switch ]; then
    echo "an unfinished $J_OP of $HOST (phase switch: the switch is pending; started $J_STARTED)"
  else
    echo "an unfinished $J_OP of $HOST (phase $J_PHASE, started $J_STARTED)"
  fi
}

# How to settle the journal's operation: finish it, or undo it with the other direction.
settle_hint() {
  if [ "$J_OP" = rollback ]; then
    echo "finish it (just hm-to-stow) or undo it (just stow-to-hm)"
  else
    echo "finish it (just stow-to-hm) or undo it (just hm-to-stow)"
  fi
}

# The record of the Stow links: M_P/M_R/M_D/M_K (package, path, link target, link|fold). Returns
# 1 when there is none and 2 (MANIFEST_ERROR) when it is damaged. Records of older versions (v1,
# v2: no kind column) get the kind from the checkout: a link to a directory of the package is a
# fold.
manifest_load() {
  local line pkg rel dest kind extra n=0 version="" last=""
  M_P=() M_R=() M_D=() M_K=() MANIFEST_ERROR=""
  [ -f "$MANIFEST" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    if [ "$n" -eq 1 ]; then
      case "$line" in
        "$MANIFEST_V3"*) version=3 ;;
        "$MANIFEST_V2"*) version=2 ;;
        '# Stow links of '*) version=1 ;; # the first version's format (written atomically, no end line)
        *) MANIFEST_ERROR="$MANIFEST is not a stow-to-hm record — nothing changed"; return 2 ;;
      esac
    fi
    case "$line" in
      '#'*) last="$line"; continue ;;
      '') continue ;;
    esac
    last="" kind="" extra=""
    if [ "$version" = 3 ]; then
      IFS="$TAB" read -r pkg rel dest kind extra <<<"$line"
    else
      IFS="$TAB" read -r pkg rel dest extra <<<"$line"
      if [ -d "$DOTFILES/$pkg/$rel" ] && [ ! -L "$DOTFILES/$pkg/$rel" ]; then kind="fold"; else kind="link"; fi
    fi
    case "$kind" in link | fold) ;; *) extra="${kind:-?}" ;; esac
    if [ -z "$dest" ] || [ -n "$extra" ] || ! [[ "$pkg" =~ $PKG_RE ]] || ! safe_rel "$rel"; then
      MANIFEST_ERROR="$MANIFEST is damaged (line $n: '$line') — nothing changed"
      return 2
    fi
    M_P+=("$pkg") M_R+=("$rel") M_D+=("$dest") M_K+=("$kind")
  done <"$MANIFEST"
  if [ "$version" != 1 ] && [ "$last" != "# end: ${#M_R[@]} entries" ]; then
    MANIFEST_ERROR="$MANIFEST is cut short or edited (no '# end: ${#M_R[@]} entries' line) — nothing changed"
    return 2
  fi
}

manifest_text() {
  local i=0
  echo "$MANIFEST_V3 — the Stow links of $HOST before the Stow → Home Manager cutover ($(now))."
  echo "# package<TAB>path below \$HOME<TAB>link target<TAB>link, or fold (a directory linked whole)."
  echo "# Written once; _install/stow-to-hm.sh --rollback replays it exactly."
  while [ "$i" -lt "${#SCAN_R[@]}" ]; do
    printf '%s\t%s\t%s\t%s\n' "${SCAN_P[$i]}" "${SCAN_R[$i]}" "${SCAN_D[$i]}" "${SCAN_K[$i]}"
    i=$((i + 1))
  done
  echo "# end: ${#SCAN_R[@]} entries"
}

# Every scanned Stow link can go into the record and come back exactly: a plain path below $HOME
# and a link target without a control character. PROBLEMS otherwise. The cutover checks it before
# it changes anything (a newline would leave a record the rollback cannot read).
check_recordable() {
  local i=0
  PROBLEMS=()
  while [ "$i" -lt "${#SCAN_R[@]}" ]; do
    if ! safe_rel "${SCAN_R[$i]}" || ! plain "${SCAN_R[$i]}" || ! plain "${SCAN_D[$i]}"; then
      PROBLEMS+=("$(printf '~/%q -> %q' "${SCAN_R[$i]}" "${SCAN_D[$i]}"): a control character (or an unusual path) the record cannot keep — rename it in $DOTFILES/${SCAN_P[$i]} and restow, or remove the link")
    fi
    i=$((i + 1))
  done
  [ "${#PROBLEMS[@]}" -eq 0 ]
}

manifest_write() {
  if ! check_recordable; then
    print_problems
    die "cannot record the Stow links (above)"
  fi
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
    # 9>&-: a daemon git may start (fsmonitor) must not hold the run's lock.
    git -C "$REPO" add -- "$HOST_REL" 9>&- || warn "cannot stage $HOST_REL — the flake does not see it until it is staged"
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
        if [ "$IN_GIT" -eq 1 ]; then git -C "$REPO" rm --cached --quiet -- "$HOST_REL" >/dev/null 2>&1 9>&- || true; fi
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

# The system this operation switches to (SYSTEM_OUT): built — nothing is activated yet — or, with
# --no-build, only evaluated. The switch counts once darwin-rebuild exited 0 and
# /run/current-system is that system (switch_succeeded).
build_system() {
  local out
  if [ "$BUILD" -eq 1 ]; then
    info "Building $HOST (nothing is activated yet)…"
    out="$("$NIX" "${NIXF[@]}" build --no-link --print-out-paths "$FLAKE#darwinConfigurations.$HOST.system" 9>&-)" ||
      die "the build failed"
  else
    out="$(nix_eval "$FLAKE#darwinConfigurations.$HOST.system.outPath")" ||
      die "cannot evaluate the system of $HOST — see the error above"
  fi
  case "$out" in
    "$STORE"/*) SYSTEM_OUT="$out" ;;
    *) die "the system of $HOST is '$out', not a path in $STORE" ;;
  esac
}

active_system() { readlink "$CURRENT_SYSTEM" 2>/dev/null || true; }

# /run/current-system is the system this operation built. Alone it proves nothing (it may have
# been active before); switch_succeeded adds the exit status of this run's switch.
switch_active() { [ -n "$SYSTEM_OUT" ] && [ "$(active_system)" = "$SYSTEM_OUT" ]; }

# After an undo: the system active now is the one from before the first operation (a journal of
# an older version did not record it — then the links decide alone, as they did there).
start_active() { [ -z "$BEFORE" ] || [ "$(active_system)" = "$BEFORE" ]; }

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

# darwin-rebuild switch of this checkout. SWITCH_RC: its exit status, the only evidence that
# this run's switch got through — empty until it returns (a run interrupted during the switch
# has none). The transcript stays in $SWITCH_LOG.
run_switch() {
  local log rc
  SWITCH_RC=""
  checkpoint switch
  info "$(switch_command)"
  ensure_state_dir || die "cannot use $STATE_DIR"
  log="$(mktemp "$STATE_DIR/.switch.XXXXXX")" || die "cannot create a log file in $STATE_DIR"
  set +e
  # The subshell is the lock's supervisor: it keeps fd 9 and waits for sudo, so the lock lasts as
  # long as the activation even if this script is killed or the activation closes its output
  # (`exit` after sudo stops bash from exec-ing sudo in its place). tee does not hold the lock.
  (
    sudo -H "$DARWIN_REBUILD" switch --flake "$FLAKE#$HOST" 2>&1
    exit $?
  ) | tee "$log" 9>&-
  rc=${PIPESTATUS[0]}
  set -e
  SWITCH_RC="$rc"
  mv -f -- "$log" "$SWITCH_LOG" 2>/dev/null || rm -f -- "$log"
}

# The switch got through: darwin-rebuild exited 0 in this run and /run/current-system is the
# system this run built. A system that was active before proves nothing.
switch_succeeded() { [ "$SWITCH_RC" = 0 ] && switch_active; }

# How the switch ended, for messages: its exit status, or that it never returned.
switch_outcome() {
  if [ -z "$SWITCH_RC" ]; then
    echo "the switch was interrupted"
  elif [ "$SWITCH_RC" -ne 0 ]; then
    echo "darwin-rebuild switch exit $SWITCH_RC"
  elif switch_active; then
    echo "darwin-rebuild switch exit 0"
  else
    echo "darwin-rebuild switch exit 0, but $(active_system | sed 's/^$/no system/') is active, not $SYSTEM_OUT"
  fi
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
# one in $CREATED first. A recorded fold takes back the directory Home Manager made in its place
# once that is empty (Home Manager's links go first). Taken paths are left alone
# (check_stow_state reports them).
replay_manifest() { # <record: 0|1>
  local i=0 rel dest link n=0 folded
  while [ "$i" -lt "${#M_R[@]}" ]; do
    rel="${M_R[$i]}" dest="${M_D[$i]}" link="$HOME/${M_R[$i]}" folded=0
    i=$((i + 1))
    ancestors_real "$rel" || continue
    if [ "${M_K[$((i - 1))]}" = fold ] && [ -d "$link" ] && [ ! -L "$link" ]; then
      clear_fold_dir "$rel"
      folded=1
    fi
    if [ -L "$link" ] || [ -e "$link" ]; then continue; fi
    mkdir -p -- "$(dirname -- "$link")" || continue
    if [ "$1" -eq 1 ]; then record_line "$CREATED" "$rel$TAB$dest" || return 1; fi
    ln -s -- "$dest" "$link" || continue
    n=$((n + 1))
    if [ "$n" -eq 1 ]; then checkpoint replay; fi
    if [ "$folded" -eq 1 ]; then checkpoint replay-fold; fi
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
# first) — and the path itself free, recorded already, or a dotfile link of Home Manager. A
# recorded fold may also be a directory that holds nothing but Home Manager's links (it goes).
check_replay_paths() {
  local i=0 rel dest kind anc rest below_hm
  PROBLEMS=()
  if [ -L "$HOME" ] || [ ! -d "$HOME" ]; then PROBLEMS+=("\$HOME ($HOME) is not a real directory"); fi
  while [ "$i" -lt "${#M_R[@]}" ]; do
    rel="${M_R[$i]}" dest="${M_D[$i]}" kind="${M_K[$i]}"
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
    elif [ "$kind" = fold ] && [ -d "$HOME/$rel" ] && targets_below "$rel"; then
      check_fold_dir "${M_P[$((i - 1))]}" "$rel" "$rel"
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
    elif [ ! -L "$HOME/$rel" ] && [ -d "$HOME/$rel" ] && [ "${M_K[$((i - 1))]}" = fold ]; then
      PROBLEMS+=("~/$rel is a directory with something in it where the Stow fold goes (recorded: $dest) — move its content into $DOTFILES/${M_P[$((i - 1))]}/$rel or away")
    elif [ ! -L "$HOME/$rel" ]; then
      PROBLEMS+=("~/$rel is missing (recorded: $dest)")
    elif [ "$(readlink "$HOME/$rel")" != "$dest" ]; then
      PROBLEMS+=("~/$rel links to $(readlink "$HOME/$rel"), recorded: $dest")
    fi
  done
  [ "${#PROBLEMS[@]}" -eq 0 ]
}

# ── Recovery ─────────────────────────────────────────────────────────────
# The undo has put the links back on the side the host started on. The journal closes when the
# system that was active then is active now. Otherwise a switch (of this run or of an earlier one
# that this run took over) activated the other side's system: the journal stays — "switch
# pending" — until a run's switch makes the active system match the links again.
undone() { # <op> <what is back> <the run that switches this side>
  local phase="$PHASE" again="just stow-to-hm"
  [ "$1" != rollback ] || again="just hm-to-stow"
  if start_active; then
    log_event "$1" "undone"
    journal_close
    info "Back as before: $2."
    if [ "$phase" = switch ]; then
      echo "    The switch did not get through (transcript: $SWITCH_LOG). Fix its cause, then run $again again."
    fi
    return 0
  fi
  log_event "$1" "undone; switch pending ($(active_system) is active, not $BEFORE)"
  [ "$phase" = switch ] || journal_write "$OP" switch
  info "Back as before: $2."
  warn "but the active system ($(active_system)) is not the one from before — a switch activated the other side's. The journal stays ($JOURNAL) until a switch activates this side again: run $3 (it switches and verifies)."
  return 1
}

# Back to Stow without a switch: Home Manager's links go, the recorded Stow links come back
# (folds included), manageLinks = false.
undo_cutover() {
  local mstat=0
  warn "the ${OP:-cutover} did not finish — putting the Stow links and nix/hosts/$HOST.nix back"
  remove_hm_links
  manifest_load || mstat=$?
  if [ "$mstat" -eq 0 ]; then replay_manifest 0; elif [ "$mstat" -eq 2 ]; then warn "$MANIFEST_ERROR"; fi
  host_opt_in false || warn "could not set manageLinks = false in nix/hosts/$HOST.nix"
  if check_stow_state && read_links && [ "$MANAGE" = false ]; then
    undone "${OP:-cutover}" "Stow links the dotfiles of $HOST (manageLinks = false)" "just hm-to-stow"
    return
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
    undone "${OP:-rollback}" "Home Manager links the dotfiles of $HOST (manageLinks = true)" "just stow-to-hm"
    return
  fi
  echo "ERROR: could not put everything back:" >&2
  print_problems
  echo "The journal stays ($JOURNAL). Settle it: $0 --host $HOST (Home Manager) or $0 --rollback --host $HOST (Stow)" >&2
  return 1
}

# The links verify and this run's switch got through: the operation is complete.
complete() { # <op>
  log_event "$1" "complete"
  journal_close
}

# The links verify, but this run's switch did not get through — it failed or was interrupted, or
# did not activate the system this run built. The journal stays at phase switch and the next run
# switches again; the exit trap leaves it so.
switch_pending() { # <op> <what verified> <the run that switches again>
  log_event "$1" "links verified; switch pending ($(switch_outcome))"
  RECOVERED=1
  warn "the switch of $HOST did not get through ($(switch_outcome); transcript: $SWITCH_LOG)"
  echo "$2 (verified), but its switch is pending: the journal stays ($JOURNAL) and --verify fails" >&2
  echo "until a switch of this checkout gets through. Fix the cause, then run $3 again — it switches and verifies." >&2
}

# After the cutover's switch (any outcome): keep the result when it verifies, else go back.
settle_cutover() {
  if check_hm_state; then
    if switch_succeeded; then
      complete cutover
      return
    fi
    switch_pending cutover "Home Manager links every dotfile path of $HOST" "just stow-to-hm"
    return 1
  fi
  echo "ERROR: after the switch ($(switch_outcome); transcript: $SWITCH_LOG) Home Manager does not own every dotfile link:" >&2
  print_problems
  undo_to_start || true
  return 1
}

# After the rollback's switch (any outcome): Stow's links are already back; go back only when
# they do not verify.
settle_rollback() {
  if check_stow_state; then
    if switch_succeeded; then
      complete rollback
      return
    fi
    switch_pending rollback "Stow links the dotfiles of $HOST again" "just hm-to-stow"
    return 1
  fi
  echo "ERROR: after the switch ($(switch_outcome); transcript: $SWITCH_LOG) the recorded Stow links are not all in place:" >&2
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
# result that verifies). The journal stays when that fails too. The lock goes last.
on_exit() {
  local rc=$?
  trap '' INT TERM HUP
  trap - EXIT
  set +e
  if [ -n "$PUBLISH_TMP" ]; then rm -f -- "$PUBLISH_TMP"; fi
  if [ -n "$OP" ] && [ -z "$RECOVERED" ]; then
    [ -z "$SIGNALLED" ] || warn "interrupted (SIG$SIGNALLED)"
    case "$OP:$PHASE" in
      cutover:switch) settle_cutover ;;
      rollback:switch) settle_rollback ;;
      *) undo_to_start ;;
    esac
    [ "$rc" -ne 0 ] || rc=1
  fi
  lock_release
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
# earlier, unfinished operation keeps its side, its copy of the host file and the system that
# was active before it — the state from before it.
begin_operation() { # <op>
  ensure_state_dir || die "cannot use $STATE_DIR"
  if journal_read; then
    UNDO="$J_UNDO" HOST_ORIG_KIND="$J_HOST_ORIG" STARTED="$J_STARTED" BEFORE="$J_BEFORE"
    if [ "$HOST_ORIG_KIND" = saved ] && [ ! -f "$HOST_ORIG" ]; then HOST_ORIG_KIND=""; fi
    log_event "$1" "start (pid $$), taking over $(describe_journal)"
  else
    UNDO="$(current_side)"
    STARTED="$(now)"
    BEFORE="$(active_system)"
    save_host_orig
    log_event "$1" "start (pid $$)"
  fi
  [ -n "$HOST_ORIG_KIND" ] || HOST_ORIG_KIND=absent
  journal_write "$1" prepare
}

# ── Cutover ──────────────────────────────────────────────────────────────
cmd_cutover() {
  local t i new=() gone=() strays=() opt taken="" mstat=0 record=new archive=""
  setup_links
  if journal_read; then taken="$J_OP"; fi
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
  # A new record must come back exactly through the rollback — checked before anything changes.
  if [ "$record" != keep ] && ! check_recordable; then
    echo "ERROR: these Stow links cannot be recorded for the way back — nothing changed:" >&2
    print_problems
    exit 1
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
  run_switch
  settle_cutover || exit 1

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
  local opt taken="" mstat=0 i folds=()
  setup_links
  if journal_read; then taken="$J_OP"; fi
  manifest_load || mstat=$?
  [ "$mstat" -ne 2 ] || die "$MANIFEST_ERROR"
  opt="$(opt_in_of "$HOST_FILE")"
  if [ "$mstat" -ne 0 ]; then
    # A cutover killed before it recorded anything changed the host file only.
    if [ "$taken" = cutover ] && [ "$J_PHASE" = prepare ]; then
      info "Taking over $(describe_journal): it changed only nix/hosts/$HOST.nix — putting it back"
      if [ "$DRY_RUN" -eq 1 ]; then info "Dry run — nothing changed."; return 0; fi
      confirm "Put nix/hosts/$HOST.nix back?"
      OP=cutover PHASE=prepare UNDO="$J_UNDO" HOST_ORIG_KIND="$J_HOST_ORIG" BEFORE="$J_BEFORE"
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
  i=0
  while [ "$i" -lt "${#M_R[@]}" ]; do
    if [ "${M_K[$i]}" = fold ] && [ -d "$HOME/${M_R[$i]}" ] && [ ! -L "$HOME/${M_R[$i]}" ]; then folds+=("${M_R[$i]}"); fi
    i=$((i + 1))
  done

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
  list "Stow folds back in place of the directories Home Manager made (emptied of its links, then removed):" ${folds[@]+"${folds[@]}"}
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
  run_switch
  settle_rollback || exit 1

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
    PROBLEMS+=("$(describe_journal) — $(settle_hint)")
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
  # One run at a time per home directory, from before any state is read until the exit trap has
  # verified and settled (and, should this script be killed, until its switch has exited).
  # --verify and --dry-run write no state: they lock only a lock file that exists.
  if [ "$MODE" = verify ] || [ "$DRY_RUN" -eq 1 ]; then
    lock_take 0
  else
    ensure_state_dir || die "cannot use $STATE_DIR"
    lock_take 1
  fi
  evaluate_host
  case "$MODE" in
    cutover) cmd_cutover ;;
    rollback) cmd_rollback ;;
    verify) cmd_verify ;;
  esac
}

main "$@"
