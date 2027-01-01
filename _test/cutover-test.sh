#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2088 # code for child shells in single quotes; "~/…" is expected output
# cutover-test — offline tests for the Stow ↔ Home Manager cutover and the guards around it:
#   _install/stow-to-hm.sh                   cutover, rollback, --verify, recovery journal,
#                                            pending switches, the lock, Stow folds
#   nix/modules/home/base/dotfiles-guard.sh  the read-only check that opens every activation
#   plus the nix-homebrew guards (zsh startup and Zim's PATH, `update`, just/make, install.sh,
#   claude.sh), bootstrap's host detection, the packages' Stow ignore lists and the font-cask
#   retirement.
#
# Every case runs in a throwaway $HOME with a small checkout in ~/.dotfiles: Stow packages with
# the link shapes pikachu has (top-level files, a folded directory, files inside directories the
# apps made, a path with spaces, an ignored README an older Stow run linked), the script under
# test and its host file. nix, sudo, scutil and darwin-rebuild are fakes — the fake switch runs
# the real guard first, can fail or be interrupted where a case asks, and then links like Home
# Manager into a fake store. GNU Stow is real and only ever targets the fake home. Nothing here
# touches the real $HOME, Homebrew or nix-darwin.
#
# Run it with the bash under test (the scripts run under the same interpreter):
#   bash _test/cutover-test.sh        # Homebrew bash
#   /bin/bash _test/cutover-test.sh   # macOS bash 3.2
# Needs GNU Stow, GNU coreutils (grealpath), git, zsh, jq and python3 >= 3.11.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SH="${BASH:-bash}"
GUARD="$REPO/nix/modules/home/base/dotfiles-guard.sh"
TAB="$(printf '\t')"

die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 not found — $2"; }
need stow "brew install stow"
need git "Command Line Tools"
need zsh "macOS ships it"
need jq "brew install jq"
REALPATH_GNU="$(command -v grealpath || true)"
if [ -z "$REALPATH_GNU" ] && realpath -m / >/dev/null 2>&1; then REALPATH_GNU="$(command -v realpath)"; fi
[ -n "$REALPATH_GNU" ] || die "GNU realpath not found — brew install coreutils"
PY=""
for p in python3 python3.14 python3.13 python3.12 python3.11 /opt/homebrew/bin/python3; do
  if command -v "$p" >/dev/null 2>&1 && "$p" -c 'import tomllib' 2>/dev/null; then PY="$(command -v "$p")"; break; fi
done
[ -n "$PY" ] || die "Python >= 3.11 (tomllib) required"
STOW_BIN="$(command -v stow)"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/cutover-test.XXXXXX")"
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
mkdir -p "$TMP/bin" "$TMP/gnu" "$TMP/logs" "$TMP/store"
ln -s "$REALPATH_GNU" "$TMP/gnu/realpath"
LOGS="$TMP/logs"
export FAKE_LOG="$LOGS" FAKE_GNU="$TMP/gnu" GUARD NIX_STORE_DIR="$TMP/store"
FAKE_USER="$(id -un)"
export FAKE_USER FAKE_HOST=testhost DARWIN_REBUILD="$TMP/bin/darwin-rebuild" STOW="$STOW_BIN"
unset XDG_STATE_HOME XDG_CONFIG_HOME XDG_CACHE_HOME HOMEBREW_BUNDLE_FILE

# ── Fakes ────────────────────────────────────────────────────────────────
cat >"$TMP/bin/fake-system" <<'EOF'
#!/usr/bin/env bash
# The out path of the host's system in the fake store: it follows the host file, like a build.
f="$1/hosts/$FAKE_HOST.nix" sum=absent
if [ -f "$f" ]; then sum="$(cksum <"$f" | tr -s ' ' '-' | cut -d - -f 1)"; fi
printf '%s/%s-darwin-system-%s\n' "$NIX_STORE_DIR" "$sum" "$FAKE_HOST"
EOF
cat >"$TMP/bin/scutil" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = "--get LocalHostName" ]; then echo "${FAKE_LOCALHOSTNAME:-testhost}"; exit 0; fi
exit 1
EOF
cat >"$TMP/bin/sudo" <<'EOF'
#!/usr/bin/env bash
# fake sudo: logs argv; -n true / -v succeed unless FAKE_SUDO_FAIL; -H <cmd> runs it with the
# descriptors above stderr closed, like sudo's closefrom (the run's lock does not reach it).
# FAKE_SUDO_HOLD=<dir>: while <dir>/hold exists, the first `sudo -n true` (a run past its
# preflight, about to start its operation) waits until it is removed.
printf '%s\n' "$*" >>"$FAKE_LOG/sudo.log"
case "${1:-}" in
  -n)
    [ "${2:-}" = true ] && [ -z "${FAKE_SUDO_FAIL:-}" ] || exit 1
    if [ -n "${FAKE_SUDO_HOLD:-}" ] && [ -e "$FAKE_SUDO_HOLD/hold" ] && mkdir "$FAKE_SUDO_HOLD/held" 2>/dev/null; then
      while [ -e "$FAKE_SUDO_HOLD/hold" ]; do sleep 0.05; done
    fi
    exit 0 ;;
  -v) [ -z "${FAKE_SUDO_FAIL:-}" ]; exit $? ;;
  -H)
    shift
    for fd in 3 4 5 6 7 8 9; do eval "exec $fd>&-"; done
    exec "$@" ;;
esac
echo "fake sudo: unsupported: $*" >&2
exit 1
EOF
cat >"$TMP/bin/nix" <<'EOF'
#!/usr/bin/env bash
# fake nix: the queries of stow-to-hm.sh, answered from $FAKE_TABLE and the host file (which is
# evaluated for its manageLinks line; an empty or broken one fails like Nix would).
printf '%s\n' "$*" >>"$FAKE_LOG/nix.log"
cmd="" ref=""
for a in "$@"; do
  case "$a" in
    eval | build) [ -n "$cmd" ] || cmd="$a" ;;
    *'#'*) [ -n "$ref" ] || ref="$a" ;;
  esac
done
flake="${ref%%#*}" attr="${ref#*#}"
flake="${flake#path:}"
manage() {
  local f="$flake/hosts/$FAKE_HOST.nix" v
  [ -f "$f" ] || { echo false; return 0; }
  if ! grep -q '^{' "$f" || ! grep -q '^}' "$f"; then echo "error: syntax error in $f" >&2; return 1; fi
  v="$(grep -E '^[^#]*manageLinks[[:space:]]*=[[:space:]]*(true|false)' "$f" | sed -E 's/.*=[[:space:]]*(true|false).*/\1/' | tail -n 1)"
  echo "${v:-false}"
}
case "$cmd:$attr" in
  eval:lib.hosts)
    case "$*" in *"hasAttr \"$FAKE_HOST\""*) printf yes ;; *) printf no ;; esac ;;
  eval:lib.hosts.*) printf 'workstation\t%s' "$FAKE_USER" ;;
  eval:darwinConfigurations.*.my.dotfiles)
    m="$(manage)" || exit 1
    printf 'manage\t%s\npath\t%s' "$m" "$FAKE_DOTFILES"
    while IFS= read -r line; do printf '\nlink\t%s' "$line"; done <"$FAKE_TABLE" ;;
  eval:darwinConfigurations.*.system.outPath)
    manage >/dev/null || exit 1
    fake-system "$flake" | tr -d '\n' ;;
  build:darwinConfigurations.*.system)
    manage >/dev/null || exit 1
    if [ -n "${FAKE_BUILD_FAIL:-}" ]; then echo "error: build failed (fake)" >&2; exit 1; fi
    case "$*" in *--print-out-paths*) fake-system "$flake" ;; esac ;;
  *) echo "fake nix: unsupported: $*" >&2; exit 1 ;;
esac
EOF
cat >"$TMP/bin/darwin-rebuild" <<'EOF'
#!/usr/bin/env bash
# fake darwin-rebuild switch: the real guard first (like preActivation), then the steps before
# Home Manager (FAKE_SWITCH_FAIL/FAKE_SWITCH_INTERRUPT=pre), then Home Manager's links (partial:
# after FAKE_SWITCH_PARTIAL_AT of them, default 2), then the rest (post); last, like nix-darwin's
# activate, it points $STOW_TO_HM_CURRENT_SYSTEM at the new system (after: a failure past that).
# Interrupting signals the caller like a Ctrl-C would. FAKE_SWITCH_UNLINK=<path> removes ~/<path>
# during the activation (a switch that activates, yet leaves a link out of place).
# FAKE_SWITCH_HOLD=<dir>: while <dir>/hold exists the activation waits after its first steps (it
# says so with <dir>/held). FAKE_SWITCH_NO_ACTIVATE=1: exits 0 without pointing at the new system.
printf '%s\n' "$*" >>"$FAKE_LOG/darwin-rebuild.log"
[ "${1:-}" = switch ] && [ "${2:-}" = --flake ] || { echo "fake darwin-rebuild: unsupported: $*" >&2; exit 2; }
ref="$3" flake="${ref%%#*}"
flake="${flake#path:}"
TAB="$(printf '\t')"
home="$FAKE_HOME" store="$NIX_STORE_DIR"
hostfile="$flake/hosts/$FAKE_HOST.nix" manage=false
if [ -f "$hostfile" ] && grep -Eq '^[^#]*manageLinks[[:space:]]*=[[:space:]]*true' "$hostfile"; then manage=true; fi
step() {
  if [ "${FAKE_SWITCH_FAIL:-}" = "$1" ]; then echo "error: activation failed at '$1' (fake)" >&2; exit 1; fi
  if [ "${FAKE_SWITCH_INTERRUPT:-}" = "$1" ]; then kill -INT "$PPID"; exit 130; fi
}
mkdir -p "$FAKE_STATE"
cut -f1 "$FAKE_TABLE" >"$FAKE_STATE/targets"
{
  printf '%s\n' .local .local/state .local/state/.keep
  if [ "$manage" = true ]; then
    while IFS= read -r t; do
      a=""
      rest="$t"
      while case "$rest" in */*) true ;; *) false ;; esac; do
        a="${a:+$a/}${rest%%/*}" rest="${rest#*/}"
        printf '%s\n' "$a"
      done
      printf '%s\n' "$t"
    done <"$FAKE_STATE/targets"
  fi
} | LC_ALL=C sort -u >"$FAKE_STATE/hm-paths"
PATH="$FAKE_GNU:$PATH" bash "$GUARD" "$home" "$FAKE_DOTFILES" "$manage" "$FAKE_STATE/hm-paths" "$FAKE_STATE/targets" || exit 1
# Something of the activation writes a file where a recorded Stow link goes (an undo cannot finish).
if [ -n "${FAKE_SWITCH_CLOBBER:-}" ]; then echo clobbered >"$home/$FAKE_SWITCH_CLOBBER"; fi
step pre
# The activation closes its output (tee sees EOF) but keeps running.
if [ -n "${FAKE_SWITCH_CLOSE_OUTPUT:-}" ]; then exec >/dev/null 2>&1; fi
if [ -n "${FAKE_SWITCH_HOLD:-}" ] && [ -e "$FAKE_SWITCH_HOLD/hold" ]; then
  mkdir -p "$FAKE_SWITCH_HOLD/held"
  while [ -e "$FAKE_SWITCH_HOLD/hold" ]; do sleep 0.05; done
fi
n="$(cat "$store/.gen" 2>/dev/null || echo 0)"
n=$((n + 1))
echo "$n" >"$store/.gen"
gen="$store/$(printf '%032d' "$n")-home-manager-files"
old="$(cat "$FAKE_STATE/current" 2>/dev/null || true)"
mkdir -p "$gen"
if [ "$manage" = true ]; then
  while IFS="$TAB" read -r t s; do
    mkdir -p "$(dirname "$gen/$t")"
    ln -s "$FAKE_DOTFILES/$s" "$gen/$t"
  done <"$FAKE_TABLE"
  while IFS="$TAB" read -r t s; do
    if [ -L "$home/$t" ] || [ -e "$home/$t" ]; then
      case "$(readlink "$home/$t" 2>/dev/null)" in
        "$store"/*-home-manager-files/*) ;;
        *) echo "Existing file '$home/$t' is in the way of '$gen/$t' (fake: refusing)" >&2; exit 1 ;;
      esac
    fi
  done <"$FAKE_TABLE"
  i=0
  while IFS="$TAB" read -r t s; do
    mkdir -p "$(dirname "$home/$t")"
    ln -sfn "$gen/$t" "$home/$t"
    i=$((i + 1))
    if [ "$i" -eq "${FAKE_SWITCH_PARTIAL_AT:-2}" ]; then step partial; fi
  done <"$FAKE_TABLE"
else
  while IFS="$TAB" read -r t s; do
    [ -L "$home/$t" ] || continue
    case "$(readlink "$home/$t")" in
      "$old"/*) rm -f "$home/$t" ;;
      *) echo "Existing file '$home/$t' does not link into a Home Manager generation. Skipping delete." ;;
    esac
  done <"$FAKE_TABLE"
fi
echo "$gen" >"$FAKE_STATE/current"
if [ -n "${FAKE_SWITCH_UNLINK:-}" ]; then rm -f "$home/$FAKE_SWITCH_UNLINK"; fi
step post
if [ -n "${FAKE_SWITCH_NO_ACTIVATE:-}" ]; then echo "fake switch: done, but nothing activated"; exit 0; fi
ln -sfn "$(fake-system "$flake")" "$STOW_TO_HM_CURRENT_SYSTEM"
step after
echo "fake switch: done (manageLinks = $manage)"
EOF
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = cutover-test\n\temail = cutover-test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n' >"$GIT_CONFIG_GLOBAL"

# ── Harness ──────────────────────────────────────────────────────────────
PASS=0 FAIL=0 OUT="" RC=0 H="" DOT="" STATE="" TABLE="" HOSTFILE=""

pass() { PASS=$((PASS + 1)); echo "  OK    $1"; }
fail() {
  FAIL=$((FAIL + 1))
  echo "  FAIL  $1"
  if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/        | /'; fi
}
t_rc0() { if [ "$RC" -eq 0 ]; then pass "$1"; else fail "$1 (exit $RC)" "$OUT"; fi; }
t_rc1() { if [ "$RC" -ne 0 ]; then pass "$1"; else fail "$1 (unexpected success)" "$OUT"; fi; }
t_out() { case "$OUT" in *"$2"*) pass "$1" ;; *) fail "$1 (output lacks '$2')" "$OUT" ;; esac; }
t_no_out() { case "$OUT" in *"$2"*) fail "$1 (output has '$2')" "$OUT" ;; *) pass "$1" ;; esac; }
t_eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected: $2"$'\n'"actual:   $3"; fi; }
t_true() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }
t_grep() { if grep -qF -- "$3" "$2" 2>/dev/null; then pass "$1"; else fail "$1 ('$3' not in ${2#"$TMP"/})"; fi; }
section() { echo "── $1"; }

# The fixture: a home laid out like pikachu's before the cutover, stowed by real GNU Stow.
# Options: git (the checkout is a git repository), fold (btop had not run before Stow, so Stow
# linked ~/.config/btop whole — a fold — while Home Manager links the files inside it).
new_home() { # <name> [git] [fold]
  local opt git=0 fold=0
  for opt in "${@:2}"; do
    case "$opt" in git) git=1 ;; fold) fold=1 ;; *) die "new_home: unknown option $opt" ;; esac
  done
  H="$TMP/h.$1"
  DOT="$H/.dotfiles" STATE="$H/.local/state/stow-to-hm" TABLE="$H/.fake/table"
  HOSTFILE="$DOT/nix/hosts/testhost.nix"
  rm -rf "$H"
  mkdir -p "$H/.fake" "$DOT/_install" "$DOT/nix/hosts"
  cp "$REPO/_install/stow-to-hm.sh" "$DOT/_install/"
  printf '%s\n' '# testhost — per-host overrides (fixture).' '{ host, ... }:' '{' \
    '  # Stow → Home Manager cutover (_docs/workstation-cutover.md).' \
    '  home-manager.users.${host.user}.my.dotfiles.manageLinks = false;' '}' >"$HOSTFILE"
  mkdir -p "$DOT/zsh/.config/atuin" "$DOT/zsh/.config/btop/themes" "$DOT/zsh/themes" "$DOT/git" \
    "$DOT/zed/.config/zed" "$DOT/claude/.claude" "$DOT/cursor/Library/Application Support/Cursor/User"
  echo 'zshrc' >"$DOT/zsh/.zshrc"
  echo 'atuin' >"$DOT/zsh/.config/atuin/config.toml"
  echo 'btop' >"$DOT/zsh/.config/btop/btop.conf"
  echo 'theme' >"$DOT/zsh/.config/btop/themes/mocha.theme"
  echo 'sourced' >"$DOT/zsh/themes/syntax.zsh"
  printf '%s\n' '^/themes' 'AGENTS\.md' >"$DOT/zsh/.stow-local-ignore"
  echo 'gitconfig' >"$DOT/git/.gitconfig"
  echo '{}' >"$DOT/zed/.config/zed/settings.json"
  echo 'readme' >"$DOT/zed/README.md"
  printf '%s\n' '^/README.*' 'AGENTS\.md' >"$DOT/zed/.stow-local-ignore"
  echo '{}' >"$DOT/claude/mcp-servers.json"
  echo '{}' >"$DOT/claude/.claude/settings.json"
  printf '%s\n' 'settings\.json' '^/README.*' >"$DOT/claude/.stow-local-ignore"
  echo '{}' >"$DOT/cursor/Library/Application Support/Cursor/User/settings.json"
  printf '%s\n' '\.git' '^/README.*' '^/AGENTS\.md' >"$H/.stow-global-ignore"
  printf '%s\t%s\n' \
    .zshrc zsh/.zshrc \
    .config/atuin zsh/.config/atuin \
    .config/btop/btop.conf zsh/.config/btop/btop.conf \
    .config/btop/themes/mocha.theme zsh/.config/btop/themes/mocha.theme \
    .gitconfig git/.gitconfig \
    .config/zed/settings.json zed/.config/zed/settings.json \
    "Library/Application Support/Cursor/User/settings.json" "cursor/Library/Application Support/Cursor/User/settings.json" \
    >"$TABLE"
  # The apps made these directories before Stow ran; Zed keeps its state next to its settings,
  # Claude Code its copied settings.json in ~/.claude.
  mkdir -p "$H/.config/zed/conversations" "$H/Library/Application Support/Cursor/User" "$H/.claude"
  [ "$fold" -eq 1 ] || mkdir -p "$H/.config/btop/themes"
  echo 'state' >"$H/.config/zed/conversations/c1"
  echo '{}' >"$H/.claude/settings.json"
  if [ "$git" -eq 1 ]; then
    git -C "$DOT" init -q && git -C "$DOT" add -A && git -C "$DOT" commit -q -m fixture
  fi
  HOME="$H" "$STOW_BIN" -d "$DOT" -t "$H" zsh git zed claude cursor
  ln -s .dotfiles/zed/README.md "$H/README.md" # an older Stow run, before zed ignored READMEs
  : >"$LOGS/sudo.log"
  : >"$LOGS/darwin-rebuild.log"
  : >"$LOGS/nix.log"
  export FAKE_HOME="$H" FAKE_DOTFILES="$DOT" FAKE_STATE="$H/.fake" FAKE_TABLE="$TABLE"
  export STOW_TO_HM_CURRENT_SYSTEM="$H/.fake/current-system"
  ln -sfn "$(fake-system "$DOT/nix")" "$STOW_TO_HM_CURRENT_SYSTEM" # the first switch (manageLinks = false)
}

# stow-to-hm.sh of the fixture, as the user would run it (no terminal).
run_s() {
  set +e
  OUT="$(cd "$H" && HOME="$H" "$SH" "$DOT/_install/stow-to-hm.sh" --host testhost "$@" 2>&1 </dev/null)"
  RC=$?
  set -e
}

# stow-to-hm.sh in the background, stopped by itself (SIGSTOP) at <checkpoint>; BG is its pid,
# its output goes to <out file>. run_bg/resume_bg: the same with $TMP/bg.out.
BG="" BG_RC=0 BG_OUT=""
start_bg() { # <out file> <checkpoint> [args…]
  local out="$1" point="$2" st=""
  shift 2
  (cd "$H" && HOME="$H" STOW_TO_HM_TEST_SIGNAL=STOP STOW_TO_HM_TEST_SIGNAL_AT="$point" \
    exec "$SH" "$DOT/_install/stow-to-hm.sh" --host testhost "$@" >"$out" 2>&1 </dev/null) &
  BG=$!
  for _ in $(seq 1 400); do
    st="$(ps -o state= -p "$BG" 2>/dev/null || true)"
    case "$st" in T*) return 0 ;; '') break ;; esac
    sleep 0.05
  done
  fail "the background run stops at $point (state '${st:-gone}')" "$(cat "$out")"
}
finish_bg() { # <pid> <out file> — lets the stopped run go on and waits for it
  kill -CONT "$1" 2>/dev/null || true
  set +e
  wait "$1"
  BG_RC=$?
  set -e
  BG_OUT="$(cat "$2")"
}
run_bg() { start_bg "$TMP/bg.out" "$@"; }
resume_bg() { finish_bg "$BG" "$TMP/bg.out"; }
t_bg_ok() { if [ "$BG_RC" -eq 0 ]; then pass "$1"; else fail "$1 (exit $BG_RC)" "$BG_OUT"; fi; }
t_bg_rc1() { if [ "$BG_RC" -ne 0 ]; then pass "$1"; else fail "$1 (unexpected success)" "$BG_OUT"; fi; }

# The run lock (a flock on $STATE/run.lock), probed with lockf's command form (-k keeps the file).
lock_free() { lockf -s -t 0 -k "$STATE/run.lock" true; }
lock_held() { local rc=0; lockf -s -t 0 -k "$STATE/run.lock" true || rc=$?; [ "$rc" -eq 75 ]; }
wait_lock_free() { # up to 10 s
  for _ in $(seq 1 200); do lock_free && return 0; sleep 0.05; done
  return 1
}

# Every symlink of the fixture home but the checkout and the state: "path -> target", sorted.
inventory() {
  (cd "$H" && find . \( -path ./.dotfiles -o -path ./.fake -o -path ./.local/state \) -prune -o -type l -print |
    sed 's#^\./##' | LC_ALL=C sort | while IFS= read -r l; do printf '%s -> %s\n' "$l" "$(readlink "$l")"; done)
}

all_hm() { # every table target is Home Manager's link and resolves into the checkout
  local t s
  while IFS="$TAB" read -r t s; do
    [ -L "$H/$t" ] || return 1
    case "$(readlink "$H/$t")" in "$NIX_STORE_DIR"/*-home-manager-files/*) ;; *) return 1 ;; esac
    [ "$(realpath "$H/$t")" = "$(realpath "$DOT/$s")" ] || return 1
  done <"$TABLE"
}
no_stow_links() { ! inventory | grep -q -- '-> .*\.dotfiles/'; }
no_journal() { [ ! -e "$STATE/testhost.journal" ]; }
pending() { [ -f "$STATE/testhost.journal" ] && grep -qx 'phase=switch' "$STATE/testhost.journal"; }
active() { readlink "$STOW_TO_HM_CURRENT_SYSTEM"; }
switches() { grep -c . "$LOGS/darwin-rebuild.log" || true; }
no_temp_files() { [ -z "$(find "$DOT/nix/hosts" "$H/.local/state" -name '.*.??????' 2>/dev/null)" ]; }
host_file_is() { [ "$(cat "$HOSTFILE")" = "$1" ]; }
cut_over() { # a fixture home after a clean cutover
  new_home "$@"
  run_s --yes
  [ "$RC" -eq 0 ] || { fail "fixture cutover for $1 (exit $RC)" "$OUT"; return 1; }
}

# ── Round trip ───────────────────────────────────────────────────────────
section "cutover and rollback (round trip)"
new_home roundtrip
base="$(inventory)" orig="$(cat "$HOSTFILE")"
t_eq "fixture: Stow made 8 links, an older run the README" 9 "$(printf '%s\n' "$base" | grep -c .)"
run_s --verify
t_rc0 "--verify before the cutover"
t_out "--verify reports Stow" "OK: Stow links the dotfiles of testhost (9 Stow links; manageLinks = false)"
run_s --dry-run
t_rc0 "--dry-run"
t_out "the plan names the switch" "Switch:              sudo -H $DARWIN_REBUILD switch --flake path:$DOT/nix#testhost"
t_eq "--dry-run changes no link" "$base" "$(inventory)"
t_true "--dry-run writes no state" test ! -e "$STATE"
t_true "--dry-run leaves the host file" host_file_is "$orig"
run_s --yes
t_rc0 "cutover"
t_out "cutover reports switched and verified" "(switched and verified)"
t_true "every dotfile target is Home Manager's link into the checkout" all_hm
t_true "no Stow link is left (the ignored README included)" no_stow_links
t_true "the journal is closed" no_journal
t_grep "the record ends with its entry count" "$STATE/testhost.links" "# end: 9 entries"
t_grep "the switch goes through sudo -H and the absolute darwin-rebuild" "$LOGS/sudo.log" "-H $DARWIN_REBUILD switch --flake path:$DOT/nix#testhost"
t_true "the switch uses the absolute flake path of the checkout" grep -qF -- "--flake path:$DOT/nix#testhost" "$LOGS/darwin-rebuild.log"
t_grep "the host file says true" "$HOSTFILE" "manageLinks = true;"
t_true "the switch transcript is kept" test -s "$STATE/testhost.switch.log"
run_s --verify
t_rc0 "--verify after the cutover"
t_out "--verify reports Home Manager" "OK: Home Manager links all 7 dotfile paths"
run_s --yes
t_rc0 "a second cutover run is a no-op"
t_out "… and says so" "already hands its dotfile links to Home Manager"

section "a rerun keeps the record (Stow links again after the cutover)"
cp "$STATE/testhost.links" "$TMP/record.roundtrip"
echo '{}' >"$DOT/claude/extra.json"
HOME="$H" "$STOW_BIN" -d "$DOT" -t "$H" claude # _install/claude.sh used to do this
t_true "fixture: ~/mcp-servers.json is back, ~/extra.json is new" test -L "$H/mcp-servers.json" -a -L "$H/extra.json"
run_s --yes
t_rc0 "rerun with Stow links"
t_true "the record is unchanged, byte for byte" cmp -s "$TMP/record.roundtrip" "$STATE/testhost.links"
t_grep "the link the record lacks is logged with its target" "$STATE/testhost.log" "stray Stow link ~/extra.json -> .dotfiles/claude/extra.json"
t_true "both links are gone" test ! -L "$H/mcp-servers.json" -a ! -L "$H/extra.json"
t_true "Home Manager still owns every dotfile link" all_hm
rm "$DOT/claude/extra.json"
run_s --rollback --dry-run
t_rc0 "rollback --dry-run"
t_out "the plan replays the whole record" "9 replayed exactly from $STATE/testhost.links"
run_s --rollback --yes
t_rc0 "rollback"
t_out "rollback reports the replay" "all 9 recorded links in place (switched and verified)"
t_eq "the rollback restores the links from before the cutover exactly" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_true "the journal is closed" no_journal
t_grep "the fake Home Manager skipped the Stow links" "$STATE/testhost.switch.log" "does not link into a Home Manager generation. Skipping delete."
run_s --verify
t_rc0 "--verify after the rollback"
t_out "--verify checks the record" "all 9 recorded ones in place"
run_s --rollback --yes
t_rc0 "a second rollback run is a no-op"
t_out "… and says so" "Stow already links the dotfiles of testhost"
mv "$H/.gitconfig" "$TMP/gitconfig.link"
run_s --verify
t_rc1 "--verify fails when a recorded link is missing"
t_out "… and names it" "~/.gitconfig is missing (recorded: .dotfiles/git/.gitconfig)"
ln -s .dotfiles/zsh/.zshrc "$H/.gitconfig"
run_s --verify
t_rc1 "--verify fails when a recorded link points elsewhere"
t_out "… and names it" "~/.gitconfig links to .dotfiles/zsh/.zshrc, recorded: .dotfiles/git/.gitconfig"
rm "$H/.gitconfig" && mv "$TMP/gitconfig.link" "$H/.gitconfig"

section "a new cycle archives the last record"
run_s --yes
t_rc0 "second cutover from the clean Stow home"
t_true "the last cycle's record is archived" test "$(find "$STATE" -name 'testhost.links.*' | wc -l | tr -d ' ')" -eq 1
t_grep "a new record is written" "$STATE/testhost.links" "# end: 9 entries"
run_s --rollback --yes
t_rc0 "second rollback"
t_eq "the second round trip restores the links exactly" "$base" "$(inventory)"

section "git checkout: a new host file is staged and removed again"
new_home gitnew git
git -C "$DOT" rm -q --cached nix/hosts/testhost.nix && rm "$HOSTFILE" && git -C "$DOT" commit -q -m "no host file"
base="$(inventory)"
run_s --yes
t_rc0 "cutover without a host file"
t_true "the created host file is staged (a git flake sees only tracked files)" test -n "$(git -C "$DOT" diff --cached --name-only -- nix/hosts/testhost.nix)"
t_true "the switch uses the git flake path" grep -qF -- "--flake $DOT/nix#testhost" "$LOGS/darwin-rebuild.log"
hm_system="$(active)"
FAKE_SWITCH_FAIL=pre run_s --rollback --yes
t_rc1 "rollback whose switch fails before Home Manager ran"
t_out "… keeps the Stow links it verified, but not as complete" "Stow links the dotfiles of testhost again (verified), but its switch is pending"
t_eq "… exactly" "$base" "$(inventory)"
t_true "… and drops the opt-in again (host file false)" grep -q 'manageLinks = false;' "$HOSTFILE"
t_true "the journal stays: switch pending" pending
t_eq "the cutover's system is still the active one" "$hm_system" "$(active)"
run_s --verify
t_rc1 "--verify fails while the switch is pending"
t_out "… and says so" "the switch is pending"
before_retry="$(switches)"
run_s --rollback --yes
t_rc0 "a retry is no shortcut: it switches"
t_eq "… once more" "$((before_retry + 1))" "$(switches)"
t_out "… and completes" "all 9 recorded links in place (switched and verified)"
t_true "the journal is closed" no_journal
t_eq "the rollback's system is active" "$(fake-system "$DOT/nix")" "$(active)"
t_eq "the links are as before the cutover" "$base" "$(inventory)"
run_s --verify
t_rc0 "--verify passes after the retry"
run_s --rollback --yes
t_out "a further run is the no-op" "Stow already links the dotfiles of testhost"

# ── Failures and interrupts in the cutover ───────────────────────────────
section "cutover: the switch fails before Home Manager runs (Homebrew)"
new_home prefail
base="$(inventory)" orig="$(cat "$HOSTFILE")"
FAKE_SWITCH_FAIL=pre run_s --yes
t_rc1 "the cutover fails"
t_out "it puts things back" "Back as before: Stow links the dotfiles of testhost"
t_out "it says to run the cutover again later" "Fix its cause, then run just stow-to-hm again"
t_eq "the system from before is still the active one" "$(fake-system "$DOT/nix")" "$(active)"
t_eq "every Stow link is back exactly" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_true "the journal is closed" no_journal
run_s --verify
t_rc0 "--verify passes on the restored home"

section "cutover: an undo that cannot finish keeps the journal"
new_home stuck
base="$(inventory)" orig="$(cat "$HOSTFILE")"
FAKE_SWITCH_CLOBBER=.gitconfig FAKE_SWITCH_FAIL=pre run_s --yes
t_rc1 "the cutover fails"
t_out "it says what is in the way" "~/.gitconfig is missing (recorded: .dotfiles/git/.gitconfig)"
t_eq "the recovery ran once" 1 "$(printf '%s\n' "$OUT" | grep -c 'could not put everything back')"
t_true "the journal stays" test -f "$STATE/testhost.journal"
run_s --verify
t_rc1 "--verify fails meanwhile"
rm "$H/.gitconfig"
run_s --rollback --yes
t_rc0 "--rollback settles it once the path is free"
t_eq "every Stow link is back exactly" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_true "the journal is closed" no_journal

section "cutover: the switch fails after Home Manager linked everything (activation unfinished)"
new_home postfail
stow_system="$(active)"
FAKE_SWITCH_FAIL=post run_s --yes
t_rc1 "the cutover reports the failed switch"
t_out "… keeps the verified links, but not as complete" "Home Manager links every dotfile path of testhost (verified), but its switch is pending"
t_true "Home Manager owns every dotfile link" all_hm
t_true "the journal stays: switch pending" pending
t_eq "the system from before is still the active one" "$stow_system" "$(active)"
run_s --verify
t_rc1 "--verify fails while the switch is pending"
run_s --yes
t_rc0 "the next cutover run switches again and completes"
t_out "… verified" "(switched and verified)"
t_true "the journal is closed" no_journal
t_true "Home Manager owns every dotfile link" all_hm
t_eq "the cutover's system is active" "$(fake-system "$DOT/nix")" "$(active)"

section "cutover: the switch fails after the activation finished — no exit 0, no completion"
new_home afterfail
FAKE_SWITCH_FAIL=after run_s --yes
t_rc1 "the run reports the failed switch"
t_out "… keeps the verified links, the switch pending" "Home Manager links every dotfile path of testhost (verified), but its switch is pending"
t_out "… naming the exit status" "darwin-rebuild switch exit 1"
t_eq "fixture: the activation had pointed at the new system" "$(fake-system "$DOT/nix")" "$(active)"
t_true "Home Manager owns every dotfile link" all_hm
t_true "the journal stays: switch pending" pending
run_s --verify
t_rc1 "--verify fails while the switch is pending"
before_retry="$(switches)"
run_s --yes
t_rc0 "the retry switches and completes"
t_eq "… with a switch of its own" "$((before_retry + 1))" "$(switches)"
t_true "the journal is closed" no_journal

section "cutover: darwin-rebuild exits 0 without activating the built system"
new_home noactivate
FAKE_SWITCH_NO_ACTIVATE=1 run_s --yes
t_rc1 "the cutover does not complete"
t_out "… the switch pending" "Home Manager links every dotfile path of testhost (verified), but its switch is pending"
t_out "… because the built system is not active" "darwin-rebuild switch exit 0, but"
t_true "the journal stays: switch pending" pending
run_s --yes
t_rc0 "the retry switches and completes"
t_true "the journal is closed" no_journal

section "cutover: Home Manager links half, then the switch fails"
new_home partial
base="$(inventory)" orig="$(cat "$HOSTFILE")"
FAKE_SWITCH_FAIL=partial run_s --yes
t_rc1 "the cutover fails"
t_eq "every Stow link is back exactly" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"

section "cutover: the build fails"
new_home buildfail
base="$(inventory)" orig="$(cat "$HOSTFILE")"
FAKE_BUILD_FAIL=1 run_s --yes
t_rc1 "the cutover fails"
t_eq "no link changed" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_true "nothing was switched" test ! -s "$LOGS/darwin-rebuild.log"

section "cutover --no-build: the system it switches to is evaluated, not built"
new_home nobuild
run_s --yes --no-build
t_rc0 "the cutover completes"
t_grep "… with the evaluated out path of the system" "$LOGS/nix.log" "system.outPath"
t_true "… and no build" test -z "$(grep '^build\| build ' "$LOGS/nix.log" || true)"
t_eq "the evaluated system is the active one" "$(fake-system "$DOT/nix")" "$(active)"
t_true "the journal is closed" no_journal

section "cutover: sudo is refused"
new_home nosudo
base="$(inventory)" orig="$(cat "$HOSTFILE")"
FAKE_SUDO_FAIL=1 run_s --yes
t_rc1 "the cutover stops"
t_out "… before changing anything" "nothing changed"
t_eq "no link changed" "$base" "$(inventory)"
t_true "the host file is untouched" host_file_is "$orig"
t_true "no journal was started" no_journal

section "cutover: a control character in a Stow path is refused before anything changes"
for ch in nl cr soh; do
  case "$ch" in
    nl) odd="$(printf 'odd\nname.conf')" shown="~/\$'.config/odd\\nname.conf'" ;;
    cr) odd="$(printf 'odd\rname.conf')" shown="~/\$'.config/odd\\rname.conf'" ;;
    soh) odd="$(printf 'odd\001name.conf')" shown="~/\$'.config/odd\\001name.conf'" ;;
  esac
  new_home "ctrl-$ch"
  echo x >"$DOT/zsh/.config/$odd"
  HOME="$H" "$STOW_BIN" -d "$DOT" -t "$H" zsh
  t_true "fixture ($ch): Stow linked a file with it in its name" test -L "$H/.config/$odd"
  base="$(inventory)" orig="$(cat "$HOSTFILE")"
  run_s --dry-run
  t_rc1 "($ch) the dry run already refuses"
  run_s --yes
  t_rc1 "($ch) the cutover is refused"
  t_out "($ch) … naming the link" "$shown -> "
  t_out "($ch) … before anything changed" "cannot be recorded for the way back — nothing changed"
  t_eq "($ch) no link changed" "$base" "$(inventory)"
  t_true "($ch) the host file is untouched" host_file_is "$orig"
  t_true "($ch) no journal, no record" test ! -e "$STATE/testhost.journal" -a ! -e "$STATE/testhost.links"
  t_true "($ch) nothing was built or switched" test -z "$(grep -E '^build| build ' "$LOGS/nix.log" || true)" -a ! -s "$LOGS/darwin-rebuild.log"
done
rm -f "$H/.config/$odd" "$DOT/zsh/.config/$odd"
run_s --yes
t_rc0 "without it the cutover goes through"
t_grep "… and its record reads back" "$STATE/testhost.links" "# end: 9 entries"
run_s --rollback --yes
t_rc0 "… and so does the way back"

for point in publish-host-file publish-manifest unstow switch; do
  section "cutover: Ctrl-C at $point"
  new_home "int-$point"
  base="$(inventory)" orig="$(cat "$HOSTFILE")"
  STOW_TO_HM_TEST_SIGNAL_AT="$point" run_s --yes
  t_rc1 "the cutover stops"
  t_out "it reports the interrupt" "interrupted (SIGINT)"
  t_eq "every Stow link is back exactly" "$base" "$(inventory)"
  t_true "the host file is back byte for byte" host_file_is "$orig"
  t_true "the journal is closed" no_journal
  t_true "no temporary file is left" no_temp_files
done

section "cutover: Ctrl-C while Home Manager links"
new_home int-partial
base="$(inventory)" orig="$(cat "$HOSTFILE")"
FAKE_SWITCH_INTERRUPT=partial run_s --yes
t_rc1 "the cutover stops"
t_eq "every Stow link is back exactly" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"

section "cutover: Ctrl-C after Home Manager linked everything"
new_home int-post
FAKE_SWITCH_INTERRUPT=post run_s --yes
t_rc1 "the run reports the interrupted switch"
t_true "the verified result stays" all_hm
t_true "the journal stays: switch pending" pending
run_s --yes
t_rc0 "the next run switches again and completes"
t_true "the journal is closed" no_journal

# ── Interrupts in the rollback ───────────────────────────────────────────
for point in publish-hm-record relink replay; do
  section "rollback: Ctrl-C at $point"
  cut_over "rint-$point" || continue
  hm="$(inventory)" cut="$(cat "$HOSTFILE")"
  STOW_TO_HM_TEST_SIGNAL_AT="$point" run_s --rollback --yes
  t_rc1 "the rollback stops"
  t_eq "Home Manager's links are back exactly" "$hm" "$(inventory)"
  t_true "the host file is back byte for byte (true)" host_file_is "$cut"
  t_true "the journal is closed" no_journal
  run_s --verify
  t_rc0 "--verify passes (Home Manager)"
done

section "rollback: Ctrl-C as the switch starts (the links are Stow's already)"
cut_over rint-switch
STOW_TO_HM_TEST_SIGNAL_AT=switch run_s --rollback --yes
t_rc1 "the run reports the interrupt"
t_out "… keeps the verified Stow links, the switch pending" "Stow links the dotfiles of testhost again (verified), but its switch is pending"
t_true "the journal stays: switch pending" pending
t_true "the host file says false" grep -q 'manageLinks = false;' "$HOSTFILE"
run_s --rollback --yes
t_rc0 "the next rollback run switches and completes"
t_true "the journal is closed" no_journal

section "rollback: Ctrl-C after the switch ran"
cut_over rint-post
FAKE_SWITCH_INTERRUPT=post run_s --rollback --yes
t_rc1 "the run reports the interrupted switch"
t_true "Stow's links stay (verified), the switch pending" pending
run_s --verify
t_rc1 "--verify fails while the switch is pending"
run_s --rollback --yes
t_rc0 "the next rollback run switches and completes"
run_s --verify
t_rc0 "--verify passes (Stow)"

section "rollback: the switch activates, yet a link is out of place — undone, switch pending"
cut_over undo-active
hm="$(inventory)" hm_system="$(active)"
FAKE_SWITCH_UNLINK=.gitconfig run_s --rollback --yes
t_rc1 "the rollback fails"
t_out "… after a switch that got through" "after the switch (darwin-rebuild switch exit 0; transcript:"
t_out "… names the link" "~/.gitconfig is missing (recorded: .dotfiles/git/.gitconfig)"
t_eq "Home Manager's links are back exactly" "$hm" "$(inventory)"
t_grep "the host file says true again" "$HOSTFILE" "manageLinks = true;"
t_out "… but the active system is the rollback's: it says so" "is not the one from before"
t_true "the journal stays: switch pending" pending
run_s --verify
t_rc1 "--verify fails meanwhile"
run_s --yes
t_rc0 "the cutover direction switches Home Manager's side back in"
t_true "the journal is closed" no_journal
t_true "Home Manager owns every dotfile link" all_hm
t_eq "the cutover's system is active again" "$hm_system" "$(active)"

# ── A killed run ─────────────────────────────────────────────────────────
section "a killed cutover leaves the journal; --rollback undoes it"
new_home killed
base="$(inventory)" orig="$(cat "$HOSTFILE")"
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_eq "the run was killed" 137 "$RC"
t_true "the journal stays" test -f "$STATE/testhost.journal"
run_s --verify
t_rc1 "--verify fails while an operation is unfinished"
t_out "… and says which" "an unfinished cutover of testhost (phase unstow"
run_s --rollback --yes
t_rc0 "--rollback undoes the killed cutover"
t_eq "every Stow link is back exactly" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_true "the journal is closed" no_journal

section "a killed cutover; the next cutover run finishes it"
new_home killed2
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_eq "the run was killed" 137 "$RC"
run_s --dry-run
t_out "the next run takes the journal over" "Takes over:          an unfinished cutover of testhost"
run_s --yes
t_rc0 "the cutover finishes"
t_true "Home Manager owns every dotfile link" all_hm
t_true "the journal is closed" no_journal

section "a cutover killed before it recorded anything"
new_home killed3
base="$(inventory)" orig="$(cat "$HOSTFILE")"
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=publish-manifest run_s --yes
t_eq "the run was killed" 137 "$RC"
run_s --rollback --yes
t_rc0 "--rollback puts the host file back"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_eq "no link changed" "$base" "$(inventory)"
t_true "the journal is closed" no_journal

section "the rollback of a killed cutover, its switch failing: the system from before proves nothing"
new_home killedpre
base="$(inventory)" orig="$(cat "$HOSTFILE")" stow_system="$(active)"
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_eq "fixture: the cutover was killed after stow -D" 137 "$RC"
FAKE_SWITCH_FAIL=pre run_s --rollback --yes
t_rc1 "the rollback reports the failed switch"
t_out "… the Stow links verify, its switch pending" "Stow links the dotfiles of testhost again (verified), but its switch is pending"
t_eq "the links are back as before" "$base" "$(inventory)"
t_true "the host file is back byte for byte" host_file_is "$orig"
t_eq "fixture: the system from before is active all along" "$stow_system" "$(active)"
t_true "the journal stays: switch pending" pending
run_s --verify
t_rc1 "--verify fails meanwhile"
before_retry="$(switches)"
run_s --rollback --yes
t_rc0 "the retry switches and completes"
t_eq "… with a switch of its own" "$((before_retry + 1))" "$(switches)"
t_true "the journal is closed" no_journal
t_eq "the links are as before the cutover" "$base" "$(inventory)"
run_s --verify
t_rc0 "--verify passes (Stow)"

section "a killed rollback; the cutover direction undoes it"
cut_over killed4
hm="$(inventory)"
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=replay run_s --rollback --yes
t_eq "the run was killed" 137 "$RC"
run_s --yes
t_rc0 "the cutover run takes the rollback back"
t_true "Home Manager owns every dotfile link" all_hm
t_true "the journal is closed" no_journal

# ── State files ──────────────────────────────────────────────────────────
section "state: no writes through symlinks"
new_home symdir
base="$(inventory)"
mkdir -p "$H/.local/state" "$TMP/elsewhere"
ln -s "$TMP/elsewhere" "$STATE"
run_s --yes
t_rc1 "a symlinked state directory is refused"
t_out "… with the reason" "must be a real directory"
t_eq "no link changed" "$base" "$(inventory)"
t_true "nothing was written through the link" test -z "$(ls -A "$TMP/elsewhere")"

new_home symfile
base="$(inventory)"
mkdir -p "$STATE"
echo precious >"$TMP/precious"
ln -s "$TMP/precious" "$STATE/testhost.links"
run_s --yes
t_rc1 "a symlinked record is refused"
t_eq "the file behind it is untouched" precious "$(cat "$TMP/precious")"
t_eq "no link changed" "$base" "$(inventory)"

new_home symtmp
echo precious >"$TMP/precious2"
mkdir -p "$STATE"
ln -s "$TMP/precious2" "$STATE/testhost.links.tmp" # the old fixed temp name
run_s --yes
t_rc0 "a planted symlink at the old temp name is harmless"
t_eq "the file behind it is untouched" precious "$(cat "$TMP/precious2")"
t_grep "the record is written" "$STATE/testhost.links" "# end: 9 entries"

new_home symhost
base="$(inventory)"
mv "$HOSTFILE" "$TMP/hostfile.real"
ln -s "$TMP/hostfile.real" "$HOSTFILE"
run_s --yes
t_rc1 "a symlinked host file is refused"
t_eq "no link changed" "$base" "$(inventory)"

# ── Rollback preflight ───────────────────────────────────────────────────
section "rollback preflight: recorded paths stay inside \$HOME"
cut_over redirect
hm="$(inventory)"
mv "$H/.config/zed" "$TMP/outside-zed"
ln -s "$TMP/outside-zed" "$H/.config/zed"
before_outside="$(ls -A "$TMP/outside-zed")"
run_s --rollback --yes
t_rc1 "a redirected directory above a recorded link is refused"
t_out "… before anything changed" "the directory ~/.config/zed above it is a symlink"
t_eq "nothing was written outside the home" "$before_outside" "$(ls -A "$TMP/outside-zed")"
t_true "the opt-in is untouched (true)" grep -q 'manageLinks = true;' "$HOSTFILE"
rm "$H/.config/zed" && mv "$TMP/outside-zed" "$H/.config/zed"
t_eq "Home Manager's links are untouched" "$hm" "$(inventory)"

echo occupied >"$H/README.md"
run_s --rollback --yes
t_rc1 "an occupied recorded path is refused"
t_out "… and named" "~/README.md exists"
t_eq "Home Manager's links are untouched" "$hm" "$(inventory)"
rm "$H/README.md"

cp "$STATE/testhost.links" "$TMP/record.redirect"
printf 'zsh\t../outside\t.dotfiles/zsh/.zshrc\n' >>"$STATE/testhost.links"
run_s --rollback --yes
t_rc1 "a tampered record is refused"
t_out "… as damaged" "is damaged"
cp "$TMP/record.redirect" "$STATE/testhost.links"
sed -i.bak '$d' "$STATE/testhost.links" && rm -f "$STATE/testhost.links.bak"
run_s --rollback --yes
t_rc1 "a record without its end line is refused"
t_out "… as cut short" "cut short"
cp "$TMP/record.redirect" "$STATE/testhost.links"
t_eq "Home Manager's links are untouched" "$hm" "$(inventory)"

section "rollback --restow: a refused Stow run fails and goes back"
cut_over restow
hm="$(inventory)"
mkdir -p "$DOT/zsh/.config/newtool" "$H/.config/newtool"
echo new >"$DOT/zsh/.config/newtool/config"
echo mine >"$H/.config/newtool/config"
run_s --rollback --restow --yes
t_rc1 "the rollback fails"
t_out "… because stow refused" "stow refused"
t_no_out "… without a success message" "Stow links the dotfiles of testhost again"
t_eq "Home Manager's links are back exactly" "$hm" "$(inventory)"
t_eq "the conflicting file is untouched" mine "$(cat "$H/.config/newtool/config")"
rm -rf "$H/.config/newtool"
run_s --rollback --restow --yes
t_rc0 "--restow without a conflict"
t_true "stow linked the new file" test -L "$H/.config/newtool"

section "a failing rerun from a cut-over home stays with Home Manager"
cut_over rerunfail
hm="$(inventory)" cut="$(cat "$HOSTFILE")"
echo '{}' >"$DOT/claude/extra.json"
HOME="$H" "$STOW_BIN" -d "$DOT" -t "$H" claude
with_strays="$(inventory)"
FAKE_BUILD_FAIL=1 run_s --yes
t_rc1 "the rerun fails (build)"
t_out "… and goes back to Home Manager, not to Stow" "Back as before: Home Manager links the dotfiles of testhost"
t_eq "the links are as before the rerun" "$with_strays" "$(inventory)"
t_true "the host file still says true" host_file_is "$cut"
t_true "the journal is closed" no_journal
STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_rc1 "a rerun interrupted after stow -D"
t_true "Home Manager still owns every dotfile link" all_hm
t_true "the journal is closed" no_journal
rm "$DOT/claude/extra.json"

section "a rerun that only removes stray links, its switch failing: the active system proves nothing"
cut_over rerunpre
hm_system="$(active)"
echo '{}' >"$DOT/claude/extra.json"
HOME="$H" "$STOW_BIN" -d "$DOT" -t "$H" claude
t_eq "fixture: the rerun builds the system that is active already" "$hm_system" "$(fake-system "$DOT/nix")"
FAKE_SWITCH_FAIL=pre run_s --yes
t_rc1 "the rerun reports the failed switch"
t_out "… the links verify, its switch pending" "Home Manager links every dotfile path of testhost (verified), but its switch is pending"
t_true "the stray links are gone" test ! -L "$H/mcp-servers.json" -a ! -L "$H/extra.json"
t_true "the journal stays: switch pending" pending
run_s --verify
t_rc1 "--verify fails while the switch is pending"
before_retry="$(switches)"
run_s --yes
t_rc0 "the retry is no shortcut: it switches and completes"
t_eq "… once more" "$((before_retry + 1))" "$(switches)"
t_true "the journal is closed" no_journal
t_true "Home Manager owns every dotfile link" all_hm
run_s --verify
t_rc0 "--verify passes after the retry"
rm "$DOT/claude/extra.json"

section "a reversal that fails keeps the side from before the first operation"
cut_over reversal
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=replay run_s --rollback --yes
t_eq "the rollback was killed" 137 "$RC"
FAKE_BUILD_FAIL=1 run_s --yes
t_rc1 "the cutover run that takes it back fails (build)"
t_true "Home Manager owns every dotfile link again (the side before the rollback)" all_hm
t_true "the journal is closed" no_journal

section "rollback without a record"
cut_over norecord
rm "$STATE/testhost.links"
run_s --rollback --yes
t_rc1 "is refused"
t_out "… pointing at --restow" "--restow lets Stow recreate the links"

# ── Folded directories ───────────────────────────────────────────────────
section "a folded directory: Stow linked ~/.config/btop whole, Home Manager links files inside"
new_home fold fold
base="$(inventory)"
t_eq "fixture: Stow folded ~/.config/btop" "../.dotfiles/zsh/.config/btop" "$(readlink "$H/.config/btop")"
run_s --yes
t_rc0 "cutover"
t_grep "the record marks the fold" "$STATE/testhost.links" "zsh${TAB}.config/btop${TAB}../.dotfiles/zsh/.config/btop${TAB}fold"
t_grep "… and the file links as links" "$STATE/testhost.links" "git${TAB}.gitconfig${TAB}.dotfiles/git/.gitconfig${TAB}link"
t_true "Home Manager made ~/.config/btop a real directory" test -d "$H/.config/btop" -a ! -L "$H/.config/btop"
t_true "every dotfile target is Home Manager's link" all_hm
run_s --yes
t_out "a rerun is the no-op" "already hands its dotfile links to Home Manager"
hm="$(inventory)"
echo 'state' >"$H/.config/btop/btop.log" # btop writes its log next to its config
run_s --rollback --yes
t_rc1 "the rollback refuses a file in the fold's place that Home Manager did not link"
t_out "… names it" "~/.config/btop/btop.log is not one of Home Manager's links"
t_eq "… and changes nothing" "$hm" "$(inventory)"
t_true "… starts no journal" no_journal
mv "$H/.config/btop/btop.log" "$DOT/zsh/.config/btop/btop.log"
mkdir "$H/.config/btop/cache"
run_s --rollback --yes
t_rc1 "… or a directory off Home Manager's paths"
t_out "… named too" "~/.config/btop/cache is not one of Home Manager's links"
rmdir "$H/.config/btop/cache"
run_s --rollback --dry-run
t_out "the plan names the fold that comes back" "Stow folds back in place of the directories Home Manager made"
t_out "… ~/.config/btop" "~/.config/btop"
run_s --rollback --yes
t_rc0 "rollback"
t_eq "the links are back exactly, the fold included" "$base" "$(inventory)"
t_true "Home Manager's directory gave way to the fold" test -L "$H/.config/btop"
t_eq "the file moved into the checkout is there through the fold" state "$(cat "$H/.config/btop/btop.log")"
t_true "the journal is closed" no_journal
run_s --verify
t_rc0 "--verify passes (Stow)"
rm "$DOT/zsh/.config/btop/btop.log"
run_s --yes
t_rc0 "a second cycle from the fold"
run_s --rollback --yes
t_eq "… round trip again exact" "$base" "$(inventory)"

for at in 3 4; do
  section "a folded directory: Home Manager links $at paths, then the switch fails"
  new_home "foldpartial$at" fold
  base="$(inventory)" orig="$(cat "$HOSTFILE")"
  FAKE_SWITCH_PARTIAL_AT="$at" FAKE_SWITCH_FAIL=partial run_s --yes
  t_rc1 "the cutover fails"
  t_out "… and puts everything back" "Back as before: Stow links the dotfiles of testhost"
  t_eq "the fold is back exactly (Home Manager's directory is gone)" "$base" "$(inventory)"
  t_true "the host file is back byte for byte" host_file_is "$orig"
  t_true "the journal is closed" no_journal
done

section "a folded directory: Ctrl-C while Home Manager links inside it"
new_home foldint fold
base="$(inventory)"
FAKE_SWITCH_PARTIAL_AT=3 FAKE_SWITCH_INTERRUPT=partial run_s --yes
t_rc1 "the cutover stops"
t_eq "the fold is back exactly" "$base" "$(inventory)"
t_true "the journal is closed" no_journal

section "a folded directory: the rollback is interrupted right after the fold came back"
cut_over foldrint fold
hm="$(inventory)"
STOW_TO_HM_TEST_SIGNAL_AT=replay-fold run_s --rollback --yes
t_rc1 "the rollback stops"
t_eq "Home Manager's links are back exactly" "$hm" "$(inventory)"
t_true "… in its real directory again" test -d "$H/.config/btop" -a ! -L "$H/.config/btop"
t_true "the journal is closed" no_journal
run_s --verify
t_rc0 "--verify passes (Home Manager)"

section "a folded directory: an older record (v2, no kind column) — the checkout tells the fold"
cut_over foldv2 fold
awk -F '\t' -v OFS='\t' 'NR == 1 { sub(/manifest v3/, "manifest v2") } /^#/ { print; next } { print $1, $2, $3 }' \
  "$STATE/testhost.links" >"$TMP/v2.links" && mv "$TMP/v2.links" "$STATE/testhost.links"
t_true "fixture: a v2 record" grep -q '^# stow-to-hm manifest v2' "$STATE/testhost.links"
run_s --rollback --yes
t_rc0 "the rollback replays it"
t_true "… the fold included" test -L "$H/.config/btop"

# ── One run at a time ────────────────────────────────────────────────────
# The lock is a flock on $STATE/run.lock that the run and everything it starts share; the kernel
# drops it with the last of them. No pid is ever read back.
section "lock: a rollback meets a live cutover (it stopped in the middle of its switch phase)"
new_home lock
run_bg switch --yes
t_true "fixture: the cutover holds the lock" lock_held
t_grep "fixture: … and its journal" "$STATE/testhost.journal" "phase=switch"
journal="$(cat "$STATE/testhost.journal")" links="$(inventory)"
run_s --rollback --yes
t_rc1 "the rollback is refused"
t_out "… naming the live run" "another stow-to-hm run (pid $BG) is working on this home directory"
t_eq "… and changes no link" "$links" "$(inventory)"
t_eq "… and leaves the cutover's journal alone" "$journal" "$(cat "$STATE/testhost.journal")"
t_grep "… and the host file (true)" "$HOSTFILE" "manageLinks = true;"
run_s --rollback --dry-run
t_rc1 "a dry run is refused as well"
run_s --verify
t_rc1 "--verify too"
resume_bg
t_bg_ok "the cutover finishes"
t_true "Home Manager owns every dotfile link" all_hm
t_true "the journal is closed" no_journal
t_true "the lock is free" lock_free
t_true "… its file stays (a regular file)" test -f "$STATE/run.lock" -a ! -L "$STATE/run.lock"
run_s --verify
t_rc0 "--verify passes (Home Manager)"

section "lock: a cutover meets a rollback that has passed its preflight"
cut_over lock2
run_bg publish-hm-record --rollback --yes
run_s --yes
t_rc1 "the cutover is refused"
t_out "… naming the live run" "another stow-to-hm run (pid $BG) is working"
resume_bg
t_bg_ok "the rollback finishes"
t_true "the journal is closed" no_journal
run_s --verify
t_rc0 "--verify passes (Stow)"

section "lock: the race — a rollback past its preflight holds off a cutover rerun"
cut_over lockrace
echo '{}' >"$DOT/claude/extra.json"
HOME="$H" "$STOW_BIN" -d "$DOT" -t "$H" claude # strays: the cutover rerun has work to do
hold="$TMP/hold.lockrace"
mkdir -p "$hold" && : >"$hold/hold"
(cd "$H" && HOME="$H" FAKE_SUDO_HOLD="$hold" exec "$SH" "$DOT/_install/stow-to-hm.sh" --host testhost --rollback --yes \
  >"$TMP/bg.out" 2>&1 </dev/null) &
BG=$!
for _ in $(seq 1 400); do [ ! -d "$hold/held" ] || break; sleep 0.05; done
t_true "fixture: the rollback passed its preflight and waits for sudo" test -d "$hold/held"
FAKE_SUDO_HOLD="$hold" run_s --yes
t_rc1 "the cutover rerun is refused"
t_out "… naming the rollback" "another stow-to-hm run (pid $BG"
t_true "… before it started an operation" no_journal
t_grep "… and the host file is untouched (true)" "$HOSTFILE" "manageLinks = true;"
rm "$hold/hold"
set +e
wait "$BG"
BG_RC=$?
set -e
BG_OUT="$(cat "$TMP/bg.out")"
t_bg_ok "the rollback finishes"
t_true "the journal is closed" no_journal
t_grep "the host file says false" "$HOSTFILE" "manageLinks = false;"
run_s --verify
t_rc0 "--verify passes (Stow): one operation ran, not two mixed"
rm -f "$DOT/claude/extra.json" "$H/extra.json"

section "lock: taken before any state is read"
new_home lock3
run_bg locked --yes
t_true "fixture: the stopped run has read nothing yet (no journal)" no_journal
run_s --rollback --yes
t_rc1 "a second run is refused"
resume_bg
t_bg_ok "the first run finishes"

section "lock: a killed run leaves nothing to break"
new_home lock4
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=locked run_s --yes
t_eq "the run was killed holding the lock" 137 "$RC"
t_true "the kernel dropped its lock with it" lock_free
run_s --yes
t_rc0 "the next run takes the lock right away"
t_true "… and logs no broken lock" test -z "$(grep 'stale lock' "$STATE/testhost.log" || true)"
t_true "the lock is free afterwards" lock_free
mv "$STATE/run.lock" "$TMP/run.lock.real"
ln -s "$TMP/run.lock.real" "$STATE/run.lock"
run_s --verify
t_rc1 "a symlink in the lock's place is refused"
t_out "… with the reason" "run.lock must be a regular file"
rm "$STATE/run.lock" && mkdir "$STATE/run.lock"
run_s --verify
t_rc1 "a directory in the lock's place is refused"
t_true "… and nothing is left inside it" rmdir "$STATE/run.lock"

section "lock: a contender stopped right before it locks cannot get in after the lock changed hands"
new_home lockpause
base="$(inventory)"
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_eq "fixture: a cutover was killed after stow -D (its journal stays)" 137 "$RC"
start_bg "$TMP/bg.contender.out" lock --yes
contender=$BG
t_true "fixture: the contender opened the lock file and stopped before locking it" lock_free
run_bg switch --rollback --yes
t_true "a rollback takes the lock meanwhile and stops in its switch phase" lock_held
t_grep "fixture: … its journal" "$STATE/testhost.journal" "op=rollback"
journal="$(cat "$STATE/testhost.journal")" links="$(inventory)"
finish_bg "$contender" "$TMP/bg.contender.out"
t_bg_rc1 "the contender, let go, is refused"
t_true "… by the lock" grep -q "another stow-to-hm run (pid $BG) is working on this home directory" "$TMP/bg.contender.out"
t_eq "… and leaves the rollback's journal alone" "$journal" "$(cat "$STATE/testhost.journal")"
run_s --yes
t_rc1 "a third run is refused as well"
t_eq "… the journal still the rollback's" "$journal" "$(cat "$STATE/testhost.journal")"
t_eq "… and no link changed" "$links" "$(inventory)"
resume_bg
t_bg_ok "the rollback finishes"
t_true "the journal is closed" no_journal
t_eq "the links are as before the killed cutover" "$base" "$(inventory)"
run_s --verify
t_rc0 "--verify passes (Stow)"

section "lock: a killed run's switch keeps the lock until its activation exits"
new_home lockkill
hold="$TMP/hold.lockkill"
mkdir -p "$hold" && : >"$hold/hold"
(cd "$H" && HOME="$H" FAKE_SWITCH_HOLD="$hold" exec "$SH" "$DOT/_install/stow-to-hm.sh" --host testhost --yes \
  >"$TMP/bg.out" 2>&1 </dev/null) &
BG=$!
for _ in $(seq 1 400); do [ ! -d "$hold/held" ] || break; sleep 0.05; done
t_true "fixture: the cutover's switch is in its activation" test -d "$hold/held"
kill -KILL "$BG"
set +e
wait "$BG"
BG_RC=$?
set -e
t_eq "the cutover was killed (SIGKILL) during its switch" 137 "$BG_RC"
t_true "its activation still holds the lock (through tee; sudo closed it for darwin-rebuild)" lock_held
journal="$(cat "$STATE/testhost.journal")" links="$(inventory)"
run_s --rollback --yes
t_rc1 "a rollback is refused while that activation runs"
t_out "… by the lock" "another stow-to-hm run (pid"
t_eq "… and leaves the journal alone" "$journal" "$(cat "$STATE/testhost.journal")"
t_eq "… and every link" "$links" "$(inventory)"
run_s --verify
t_rc1 "--verify waits as well"
rm "$hold/hold"
t_true "the lock goes once the activation has exited" wait_lock_free
run_s --yes
t_rc0 "the next cutover run takes the journal over, switches and completes"
t_true "Home Manager owns every dotfile link" all_hm
t_true "the journal is closed" no_journal

section "lock: the switch's supervisor keeps the lock when the activation closes its output"
new_home lockquiet
hold="$TMP/hold.lockquiet"
mkdir -p "$hold" && : >"$hold/hold"
(cd "$H" && HOME="$H" FAKE_SWITCH_HOLD="$hold" FAKE_SWITCH_CLOSE_OUTPUT=1 exec "$SH" "$DOT/_install/stow-to-hm.sh" \
  --host testhost --yes >"$TMP/bg.out" 2>&1 </dev/null) &
BG=$!
for _ in $(seq 1 400); do [ ! -d "$hold/held" ] || break; sleep 0.05; done
t_true "fixture: the activation runs with its output closed" test -d "$hold/held"
kill -KILL "$BG"
set +e
wait "$BG"
set -e
t_true "the lock stays while that activation runs (tee has exited)" lock_held
run_s --rollback --yes
t_rc1 "a rollback is refused meanwhile"
t_out "… by the lock" "another stow-to-hm run (pid"
rm "$hold/hold"
t_true "the lock goes once the activation has exited" wait_lock_free
run_s --yes
t_rc0 "the next run completes the cutover"
t_true "Home Manager owns every dotfile link" all_hm

section "state: XDG_STATE_HOME does not move the lock or the journal"
new_home xdgstate
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_eq "fixture: a cutover was killed after stow -D" 137 "$RC"
t_true "its journal is in ~/.local/state/stow-to-hm" test -f "$STATE/testhost.journal"
set +e
OUT="$(cd "$H" && HOME="$H" XDG_STATE_HOME="$TMP/xdg.other" "$SH" "$DOT/_install/stow-to-hm.sh" --host testhost --verify 2>&1 </dev/null)"
RC=$?
set -e
t_rc1 "--verify with another XDG_STATE_HOME still sees the unfinished run"
t_true "nothing was written below that XDG_STATE_HOME" test ! -e "$TMP/xdg.other/stow-to-hm"
run_s --rollback --yes
t_rc0 "the undo finishes it"

section "cutover: a link target ending in a newline is refused before anything changes"
new_home nltarget
nl_name=$'nlt.conf\n'
echo x >"$DOT/zsh/.config/nlt.conf"
ln -s nlt.conf "$DOT/zsh/.config/$nl_name"
ln -s $'../.dotfiles/zsh/.config/nlt.conf\n' "$H/.config/nlt.conf"
t_true "fixture: the link resolves to the checkout's file" test "$(cat "$H/.config/nlt.conf")" = x
base="$(inventory)" orig="$(cat "$HOSTFILE")"
run_s --yes
t_rc1 "the cutover is refused"
t_out "… before anything changed" "cannot be recorded for the way back — nothing changed"
t_eq "no link changed" "$base" "$(inventory)"
t_true "the host file is untouched" host_file_is "$orig"
t_true "no journal was started" no_journal
rm -f "$DOT/zsh/.config/$nl_name"

section "lock: a pid in the state decides nothing (a reused pid that looks like stow-to-hm)"
new_home lockpid
base="$(inventory)"
STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow run_s --yes
t_eq "fixture: a cutover was killed after stow -D" 137 "$RC"
(exec -a "$DOT/_install/stow-to-hm.sh --host testhost" sleep 30) &
alien=$!
printf 'pid=%s\n' "$alien" >>"$STATE/testhost.journal" # an older journal's pid line, reused
t_true "fixture: that pid is a live process whose command names stow-to-hm" \
  test -n "$(ps -p "$alien" -o command= | grep stow-to-hm || true)"
run_s --rollback --yes
t_rc0 "the recovery is not blocked by it"
t_eq "every Stow link is back exactly" "$base" "$(inventory)"
t_true "the journal is closed" no_journal
kill "$alien" 2>/dev/null || true
wait "$alien" 2>/dev/null || true

section "lock: without lockf's descriptor form, the system Perl takes the same lock"
new_home lockperl
mkdir -p "$TMP/oldlockf"
printf '#!/bin/sh\necho "usage: lockf [-kns] [-t seconds] file command [arguments]" >&2\nexit 64\n' >"$TMP/oldlockf/lockf"
chmod +x "$TMP/oldlockf/lockf"
PATH="$TMP/oldlockf:$PATH" run_bg switch --yes
t_true "a run takes the lock through Perl" lock_held
PATH="$TMP/oldlockf:$PATH" run_s --rollback --yes
t_rc1 "a second run (Perl as well) is refused"
t_out "… by the lock" "another stow-to-hm run (pid $BG) is working"
run_s --rollback --yes
t_rc1 "… and so is one with lockf: it is the same kernel lock"
resume_bg
t_bg_ok "the first run finishes"
t_true "the lock is free" lock_free

# ── The activation guard ─────────────────────────────────────────────────
guard() { # <manage> <paths…> — runs dotfiles-guard.sh against the fixture home (targets: the table)
  local manage="$1"
  shift
  printf '%s\n' "$@" >"$H/.fake/paths"
  cut -f1 "$TABLE" >"$H/.fake/targets"
  set +e
  OUT="$(PATH="$TMP/gnu:$PATH" bash "$GUARD" "$H" "$DOT" "$manage" "$H/.fake/paths" "$H/.fake/targets" 2>&1)"
  RC=$?
  set -e
}

section "guard: Stow links on Home Manager's paths"
new_home guard
base="$(inventory)"
guard true .zshrc .config .config/atuin .config/atuin/config.toml .local .local/state
t_rc1 "Stow links (a file, a folded directory above a path) are refused"
t_out "… listed" "$H/.zshrc -> .dotfiles/zsh/.zshrc"
t_out "… the folded directory too" "$H/.config/atuin -> ../.dotfiles/zsh/.config/atuin"
t_eq "the refusal changes nothing" "$base" "$(inventory)"
guard false .local .local/state .local/state/.keep
t_rc0 "a Stow home passes when Home Manager links nothing there"
guard true "Library/Application Support/Cursor/User/settings.json"
t_rc1 "a path with spaces is checked"

section "guard: manageLinks = false over Home Manager's links"
cut_over guard2
hm="$(inventory)"
guard true .zshrc .config/atuin
t_rc0 "Home Manager's own links pass"
guard false .local
t_rc1 "a generation without the links over Home Manager's links is refused"
t_out "… naming them" "manageLinks = false, but these dotfiles are Home Manager's links"
t_eq "the refusal changes nothing" "$hm" "$(inventory)"

section "guard: rejected activations change nothing"
new_home guard3
base="$(inventory)"
sed -i.bak 's/manageLinks = false;/manageLinks = true;/' "$HOSTFILE" && rm -f "$HOSTFILE.bak"
set +e
OUT="$("$DARWIN_REBUILD" switch --flake "path:$DOT/nix#testhost" 2>&1)"
RC=$?
set -e
t_rc1 "a switch with manageLinks = true over the Stow home is refused"
t_out "… by the guard" "Home Manager would link through these GNU Stow links"
t_eq "the refused activation leaves the links as they were" "$base" "$(inventory)"
cut_over guard4
hm="$(inventory)"
mkdir -p "$TMP/stale/nix/hosts"
sed 's/manageLinks = true;/manageLinks = false;/' "$HOSTFILE" >"$TMP/stale/nix/hosts/testhost.nix"
set +e
OUT="$("$DARWIN_REBUILD" switch --flake "path:$TMP/stale/nix#testhost" 2>&1)"
RC=$?
set -e
t_rc1 "a switch from a checkout without the cutover is refused"
t_eq "Home Manager's links stay" "$hm" "$(inventory)"

# ── update nix ───────────────────────────────────────────────────────────
# zsh -f with an empty environment and only fakes (plus /usr/bin:/bin) on PATH: nothing real runs.
ZB="$TMP/zbin" ZH="$TMP/zhome"
mkdir -p "$ZB" "$ZH/.dotfiles/nix"
cp "$TMP/bin/scutil" "$ZB/scutil"
ln -s "$(command -v jq)" "$ZB/jq"
ln -s "$PY" "$ZB/python3"
cp "$REPO/update-rules.conf" "$ZH/.dotfiles/"
printf '%s\n' '{}' >"$ZH/.dotfiles/nix/flake.nix"
printf '%s\n' '{"root":"root","nodes":{"root":{"inputs":{"nixpkgs":"nixpkgs"}},"nixpkgs":{"locked":{"rev":"old"}}}}' >"$TMP/update-lock.orig"
cp "$TMP/update-lock.orig" "$ZH/.dotfiles/nix/flake.lock"
cat >"$ZB/nix" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG/unix.log"
case "$*" in
  *"flake update --flake path:"*)
    [ -z "${FAKE_LOCK_FAIL:-}" ] || exit 7
    lock="${6#path:}/flake.lock"
    [ "$lock" != "$HOME/.dotfiles/nix/flake.lock" ] || exit 8
    jq '.nodes.nixpkgs.locked.rev = "new"' "$lock" >"$lock.tmp" && mv "$lock.tmp" "$lock" ;;
  *hasAttr*"#darwinConfigurations"*)
    case "$*" in *"hasAttr \"$FAKE_FLAKE_HOST\""*) printf yes ;; *) printf no ;; esac ;;
  *"build --no-link"*) echo "$NIX_STORE_DIR/11111111111111111111111111111111-darwin-system-testhost" ;;
  *"store diff-closures"*) echo "example: 1.0 -> 2.0" ;;
  *) echo "fake nix (update): unsupported: $*" >&2; exit 1 ;;
esac
EOF2
cat >"$ZB/darwin-rebuild" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG/urebuild.log"
exit "${FAKE_REBUILD_RC:-0}"
EOF2
cat >"$ZB/sudo" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG/usudo.log"
[ "${1:-}" = -H ] && shift
exec "$@"
EOF2
chmod +x "$ZB/nix" "$ZB/darwin-rebuild" "$ZB/sudo"
zrun() { # <zsh code> [VAR=value…] — in zsh -f, HOME=$ZH, only fakes on PATH
  local code="$1"
  shift
  : >"$LOGS/unix.log"
  : >"$LOGS/urebuild.log"
  : >"$LOGS/usudo.log"
  set +e
  OUT="$(cd "$ZH" && env -i HOME="$ZH" PATH="$ZB:/usr/bin:/bin" TERM=dumb FAKE_LOG="$LOGS" NIX_STORE_DIR="$TMP/store" "$@" zsh -f -c "setopt noclobber; $code" 2>&1 </dev/null)"
  RC=$?
  set -e
}
UPD="source '$REPO/zsh/functions/update.zsh'; _UPDATE_DARWIN_REBUILD='$ZB/darwin-rebuild'"

section "update nix: the host is resolved before flake.lock changes"
zrun "$UPD; update -y nix" FAKE_LOCALHOSTNAME=testhost FAKE_FLAKE_HOST=other
t_rc1 "an unknown host fails"
t_out "… naming the flake" "testhost is no host of $ZH/.dotfiles/nix"
t_true "… before nix flake update" test -z "$(grep 'flake update' "$LOGS/unix.log" || true)"
t_true "… and switches nothing" test ! -s "$LOGS/urebuild.log"
zrun "$UPD; update -y nix" FAKE_LOCALHOSTNAME="Not A Host" FAKE_FLAKE_HOST=testhost
t_rc1 "an invalid LocalHostName fails"
mkdir -p "$ZH/.local/state/stow-to-hm" && : >"$ZH/.local/state/stow-to-hm/testhost.journal"
zrun "$UPD; update -y nix" FAKE_LOCALHOSTNAME=testhost FAKE_FLAKE_HOST=testhost
t_rc1 "an unfinished Stow ↔ Home Manager handover blocks it"
t_true "… before nix flake update" test -z "$(grep 'flake update' "$LOGS/unix.log" || true)"
rm "$ZH/.local/state/stow-to-hm/testhost.journal"

section "update nix: switch through sudo and nix-darwin's darwin-rebuild; failures propagate"
zrun "$UPD; update -y nix" FAKE_LOCALHOSTNAME=testhost FAKE_FLAKE_HOST=testhost FAKE_REBUILD_RC=1
t_rc1 "a failed switch fails update"
t_out "… and reports that it restored the original lock" "The original nix/flake.lock was restored"
t_true "the original lock is byte-identical after failure" cmp -s "$TMP/update-lock.orig" "$ZH/.dotfiles/nix/flake.lock"
t_grep "Nix updates the lock in a temporary flake" "$LOGS/unix.log" "flake update --flake path:"
t_grep "Nix builds against the temporary lock" "$LOGS/unix.log" "--reference-lock-file"
t_grep "sudo -H runs the absolute darwin-rebuild" "$LOGS/usudo.log" "-H $ZB/darwin-rebuild switch --flake $ZH/.dotfiles/nix#testhost"
zrun "$UPD; update -y nix" FAKE_LOCALHOSTNAME=testhost FAKE_FLAKE_HOST=testhost FAKE_LOCK_FAIL=1
t_rc1 "a failed nix flake update fails update"
t_true "… and switches nothing" test ! -s "$LOGS/urebuild.log"
zrun "$UPD; update -y nix" FAKE_LOCALHOSTNAME=testhost FAKE_FLAKE_HOST=testhost
t_rc0 "update nix"
t_out "… reminds to commit the lock" "Commit nix/flake.lock"
zrun "source '$REPO/zsh/functions/update.zsh'; _UPDATE_DARWIN_REBUILD=/nonexistent; update -y nix" FAKE_LOCALHOSTNAME=testhost
t_rc0 "without nix-darwin the target is skipped"
t_out "… as not installed" "(not installed)"
zrun "$UPD; update no-such-target"
t_rc1 "an unknown target fails update"

section "bootstrap.sh: the registry is read as TOML (0 registered, 1 not, 3 cannot tell)"
BH="$TMP/boot/.dotfiles"
mkdir -p "$BH/nix/hosts" "$BH/_install" "$TMP/notoml"
cp "$REPO/_install/fleet_registry.py" "$BH/_install/"
echo 'raise ImportError("tomllib blocked by cutover-test")' >"$TMP/notoml/tomllib.py"
printf '%s\n' "['pikachu']" 'role = "workstation"' 'user = "nico"' '[ "lab-mini" ]  # vm' 'role = "server"' 'user = "admin"' \
  '[bare-host]' 'role = "server"' 'user = "admin"' '[[not-a-host]]' 'x = 1' >"$BH/nix/hosts/hosts.toml"
sed -n '/^NAME_RE=/p;/^die() {/p;/^registered() {/,/^}/p;/^want_nix() {/,/^}/p' "$REPO/bootstrap.sh" >"$TMP/boot/lib.sh"
reg() { # <host> [VAR=value…] — the exit status of bootstrap.sh's registered in RC
  local h="$1"
  shift
  set +e
  env DOTFILES="$BH" "$@" "$SH" -c 'source "$1"; registered "$2"' _ "$TMP/boot/lib.sh" "$h" >/dev/null 2>&1
  RC=$?
  set -e
}
for h in pikachu lab-mini bare-host; do
  reg "$h"
  t_eq "registered: $h" 0 "$RC"
done
for h in not-a-host nope Bad_Name; do
  reg "$h"
  t_eq "not registered: $h" 1 "$RC"
done
# No tomllib (blocked, the way a fresh Mac's Python 3.9 lacks it): the strict subset reader.
reg lab-mini PYTHONPATH="$TMP/notoml"
t_eq "without tomllib, a registry with [[…]] (beyond the subset): cannot tell" 3 "$RC"
printf '%s\n' "['pikachu']" 'role = "workstation"' '["lab-mini"]  # escaped' 'role = "server"' \
  '[ghost-mini]' 'loginwindowText = "x"' >"$BH/nix/hosts/hosts.toml"
reg pikachu PYTHONPATH="$TMP/notoml"
t_eq "without tomllib: registered: pikachu" 0 "$RC"
reg lab-mini PYTHONPATH="$TMP/notoml"
t_eq "without tomllib: an escaped table name is decoded (lab-mini)" 0 "$RC"
reg nope PYTHONPATH="$TMP/notoml"
t_eq "without tomllib: not registered: nope" 1 "$RC"
printf '%s\n' '[ghost-2]' 'loginwindowText = """' '[evil-mini]' '"""' >>"$BH/nix/hosts/hosts.toml"
reg evil-mini PYTHONPATH="$TMP/notoml"
t_eq "without tomllib: a header inside a multi-line string — cannot tell, no guess" 3 "$RC"
reg evil-mini
t_eq "with tomllib: that header is no host" 1 "$RC"
rm "$BH/_install/fleet_registry.py"
reg pikachu
t_eq "without the helper: cannot tell (no header pattern any more)" 3 "$RC"
wn() { # <setup code> — bootstrap.sh's want_nix after it: exit status in RC, output in OUT
  set +e
  OUT="$(DOTFILES="$BH" "$SH" -c 'source "$1"; eval "$2"; want_nix' _ "$TMP/boot/lib.sh" "$1" 2>&1 </dev/null)"
  RC=$?
  set -e
}
wn 'HOST="" HOST_GIVEN=0 CHOICE=""'
t_rc1 "cannot tell, without --host/--nix: Homebrew + Stow"
t_out "… saying how to take the Nix path" "for the Nix path: --host <name>"
wn 'HOST=pikachu HOST_GIVEN=1 CHOICE=nix'
t_rc0 "cannot tell, with --host pikachu --nix: on to bootstrap-nix.sh"
t_out "… which checks the host once Nix is installed" "bootstrap-nix.sh checks pikachu once Nix is installed"

# ── nix-homebrew Macs ────────────────────────────────────────────────────
# A fake Homebrew prefix stands in for /opt/homebrew: the zsh files are tested as copies with
# that one path replaced. Its brew prints `shellenv` like Homebrew's and logs every other call.
FP="$TMP/opt/homebrew"
mkdir -p "$FP/bin" "$FP/sbin" "$ZH/.dotfiles/zsh/themes" "$ZH/.dotfiles/brew"
: >"$ZH/.dotfiles/zsh/themes/catppuccin_mocha-zsh-syntax-highlighting.zsh"
echo 'brew "jq"' >"$ZH/.dotfiles/brew/Brewfile.10-cli-core"
cat >"$FP/bin/brew" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG/ubrew.log"
p="$FAKE_BREW_PREFIX"
case "${1:-}" in
  shellenv)
    echo "export HOMEBREW_PREFIX=\"$p\";"
    echo "export HOMEBREW_CELLAR=\"$p/Cellar\";"
    echo "export HOMEBREW_REPOSITORY=\"$p\";"
    echo "fpath[1,0]=\"$p/share/zsh/site-functions\";"
    echo "export FPATH;"
    echo "export PATH=\"$p/bin:$p/sbin\${PATH+:\$PATH}\";"
    echo "export INFOPATH=\"$p/share/info:\${INFOPATH:-}\";"
    ;;
  outdated)
    # FAKE_BREW_OUTDATED_RC: brew outdated fails; FAKE_BREW_OUTDATED_JSON: it prints that instead.
    [ -z "${FAKE_BREW_OUTDATED_RC:-}" ] || exit "$FAKE_BREW_OUTDATED_RC"
    if [ -n "${FAKE_BREW_OUTDATED_JSON:-}" ]; then echo "$FAKE_BREW_OUTDATED_JSON"; exit 0; fi
    case "$*" in
      *--formula*) echo '{"formulae":[{"name":"kimi-cli","installed_versions":["1"],"current_version":"2"},{"name":"git","installed_versions":["1"],"current_version":"2"},{"name":"bramstein/webfonttools/sfnt2woff","installed_versions":["1"],"current_version":"2"}],"casks":[]}' ;;
      *) echo '{"formulae":[],"casks":[{"name":"zed","installed_versions":["1"],"current_version":"2"},{"name":"battle-net","installed_versions":["1"],"current_version":"2"},{"name":"font-fira-code","installed_versions":["1"],"current_version":"latest"}]}' ;;
    esac ;;
  info) echo '{"casks":[{"token":"zed","artifacts":[{"app":["Zed.app"]}]},{"token":"battle-net","artifacts":[{"installer":[{"manual":"Battle.net-Setup.app"}]}]}]}' ;;
  --version) echo "Homebrew 6.0.0 (fake)" ;;
  list) [ "$*" != "list --cask -1" ] || printf '%s\n' ${FAKE_BREW_CASKS:-} ;;
  update | upgrade | deps | cleanup | bundle | tap | trust | uninstall) ;;
  *) echo "fake brew: unsupported: $*" >&2; exit 1 ;;
esac
EOF2
chmod +x "$FP/bin/brew"
ln -s "$FP/bin/brew" "$ZB/brew"
export FAKE_BREW_PREFIX="$FP"

section "nix-homebrew Macs: interactive zsh keeps Homebrew after the Nix profiles"
block="$(awk '/^# ── Homebrew/ { f = 1 } /^# ── Zimfw/ { f = 0 } f' "$REPO/zsh/.zshrc" | sed "s#/opt/homebrew#$FP#g")"
nixpath="/etc/profiles/per-user/u/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:$FP/bin:$FP/sbin:/usr/local/bin:/usr/bin:/bin"
zshrc_block() { # <_nix_homebrew body: true|false>
  set +e
  OUT="$(env -i HOME="$ZH" PATH="$nixpath" FAKE_LOG="$LOGS" FAKE_BREW_PREFIX="$FP" TERM=dumb zsh -f -i -c "_nix_homebrew() { $1 }
$block
print -r -- \"PATH=\$PATH\"
print -r -- \"PREFIX=\$HOMEBREW_PREFIX\"
print -r -- \"FPATH1=\$fpath[1]\"" 2>&1 </dev/null)"
  RC=$?
  set -e
}
zshrc_block true
t_rc0 "the .zshrc Homebrew block runs (nix-homebrew)"
t_out "PATH keeps its order: Nix profiles first, Homebrew after them" "PATH=$nixpath"
t_out "HOMEBREW_PREFIX is exported" "PREFIX=$FP"
t_out "Homebrew's completions are on fpath" "FPATH1=$FP/share/zsh/site-functions"
zshrc_block false
t_out "a Homebrew-only Mac still puts Homebrew first (unchanged)" "PATH=$FP/bin:$FP/sbin:/etc/profiles"

section "nix-homebrew Macs: Zim's later modules find Nix's tools at startup, not Homebrew's"
# The .zshrc Zimfw block with an init.zsh generated from the real .zimrc (sourced with a zmodule
# that writes what zimfw would: `source …` lines, `if <test>; then … fi` for --if and
# --if-command) and already newer than .zimrc, so zimfw does not run. The modules are stand-ins
# — homebrew prepends $HOMEBREW_PREFIX/bin and sbin like Zim's, asdf its shims, zim-starship
# notes the starship it resolves (as `${commands[starship]}` does there) — except the local
# nix-homebrew module, which is the real one.
zimblock="$(awk '/^# ── Zimfw/ { f = 1 } /^# ── Configuration/ { f = 0 } f' "$REPO/zsh/.zshrc")"
ZM="$ZH/.config/zim"
mkdir -p "$ZM/modules/homebrew" "$ZM/modules/shims" "$ZM/modules/zim-starship" "$ZH/.config/zim-modules" "$ZH/.nix-profile/bin"
ln -sfn "$REPO/zsh/.config/zim-modules/nix-homebrew" "$ZH/.config/zim-modules/nix-homebrew"
: >"$ZM/zimfw.zsh"
printf '%s\n' 'if (( ${+HOMEBREW_PREFIX} )); then' \
  '  typeset -gU fpath=(${HOMEBREW_PREFIX}/share/zsh/site-functions ${fpath})' \
  '  typeset -gU path=(${HOMEBREW_PREFIX}/bin ${HOMEBREW_PREFIX}/sbin ${path})' 'fi' >"$ZM/modules/homebrew/init.zsh"
printf '%s\n' 'path=($HOME/.asdf/shims $path)' >"$ZM/modules/shims/init.zsh"
printf '%s\n' 'print -r -- "${commands[starship]:-none}" >"$HOME/.starship-at-startup"' >"$ZM/modules/zim-starship/init.zsh"
for d in "$ZH/.nix-profile/bin" "$FP/bin"; do printf '#!/bin/sh\n' >"$d/starship" && chmod +x "$d/starship"; done
printf '#!/bin/sh\n' >"$ZH/.nix-profile/bin/asdf" && chmod +x "$ZH/.nix-profile/bin/asdf" # asdf's module: --if-command asdf
zim_init() { # <PATH> — init.zsh as zimfw would generate it from the real .zimrc
  env -i HOME="$ZH" PATH="$1" TERM=dumb zsh -f -c '
    zmodule() {
      local name=$1 cond="" file=""
      shift
      while (( $# )); do
        case $1 in
          --if) cond=$2; shift 2 ;;
          --if-command) cond="(( \${+commands[$2]} ))"; shift 2 ;;
          -*) shift; if (( $# )) && [[ $1 != -* ]]; then shift; fi ;;
          *) shift ;;
        esac
      done
      case $name in
        homebrew) file=modules/homebrew ;;
        asdf) file=modules/shims ;;
        joke/zim-starship) file=modules/zim-starship ;;
        $HOME/.dotfiles/zsh/.config/zim-modules/nix-homebrew) file=../zim-modules/nix-homebrew ;;
        *) return 0 ;;
      esac
      file="source \"\${HOME}/.config/zim/$file/init.zsh\""
      if [[ -n $cond ]]; then print -rl -- "if $cond; then" "  $file" fi; else print -r -- $file; fi
    }
    source "$1"' _ "$REPO/zsh/.config/zim/.zimrc"
}
nixpath_zim="$ZH/.nix-profile/bin:/etc/profiles/per-user/u/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:$FP/bin:$FP/sbin:/usr/local/bin:/usr/bin:/bin"
zim_init "$nixpath_zim" >"$ZM/init.zsh"
init_line() { grep -n -F -- "$1" "$ZM/init.zsh" | head -n 1 | cut -d: -f1; }
zim_order() { # homebrew's block, then nix-homebrew's right after it, both before asdf and zim-starship
  local hb nh as st
  hb="$(init_line modules/homebrew/init.zsh)" nh="$(init_line zim-modules/nix-homebrew/init.zsh)"
  as="$(init_line modules/shims/init.zsh)" st="$(init_line modules/zim-starship/init.zsh)"
  [ -n "$hb" ] && [ -n "$nh" ] && [ -n "$as" ] && [ -n "$st" ] &&
    [ "$nh" -eq $((hb + 3)) ] && [ "$nh" -lt "$as" ] && [ "$nh" -lt "$st" ]
}
t_true "fixture: init.zsh sources the nix-homebrew module right after homebrew, before asdf and zim-starship" zim_order
t_true "… only on nix-homebrew Macs (--if _nix_homebrew)" grep -qx 'if _nix_homebrew; then' "$ZM/init.zsh"
: >"$ZM/.zimrc"
touch -t 202001010000 "$ZM/.zimrc"
zim_block() { # <_nix_homebrew body> [VAR=value…]
  local body="$1"
  shift
  rm -f "$ZH/.starship-at-startup"
  set +e
  OUT="$(env -i HOME="$ZH" PATH="$nixpath_zim" TERM=dumb "$@" zsh -f -c "_nix_homebrew() { $body }
$zimblock
print -r -- \"PATH=\$PATH\"
print -r -- \"STARSHIP=\$(cat \$HOME/.starship-at-startup)\"" 2>&1 </dev/null)"
  RC=$?
  set -e
}
starship_cache="$ZM/modules/zim-starship/starship-init.zsh"
printf 'STARSHIP_CAPTURED_TIME=$(%s/bin/starship time)\n' "$FP" >"$starship_cache" && : >"$starship_cache.zwc"
zim_block true HOMEBREW_PREFIX="$FP"
t_rc0 "the Zimfw block runs (nix-homebrew)"
t_out "a module after homebrew resolves Nix's starship at startup" "STARSHIP=$ZH/.nix-profile/bin/starship"
t_out "the finished shell: Nix profiles ahead of Homebrew, the shims a module prepended first" "PATH=$ZH/.asdf/shims:$nixpath_zim"
t_true "zim-starship's cache that called Homebrew's starship is dropped (it is made anew)" test ! -e "$starship_cache" -a ! -e "$starship_cache.zwc"
printf 'STARSHIP_CAPTURED_TIME=$(%s/.nix-profile/bin/starship time)\n' "$ZH" >"$starship_cache"
zim_block true HOMEBREW_PREFIX="$FP"
t_true "… one that calls Nix's stays" test -s "$starship_cache"
printf 'STARSHIP_CAPTURED_TIME=$(%s/bin/starship time)\n' "$FP" >"$starship_cache"
zim_block false HOMEBREW_PREFIX="$FP"
t_out "a Homebrew-only Mac keeps the modules' order (unchanged)" "PATH=$ZH/.asdf/shims:$FP/bin:$FP/sbin:$ZH/.nix-profile/bin:"
t_out "… and its modules find Homebrew's starship, as before" "STARSHIP=$FP/bin/starship"
t_true "… and its zim-starship cache stays" test -s "$starship_cache"
zim_block true
t_out "without HOMEBREW_PREFIX nothing is reordered" "PATH=$ZH/.asdf/shims:$nixpath_zim"
t_true "Linux and snic/devenv (no brew when init.zsh is made): no homebrew or nix-homebrew module at all" \
  test -z "$(zim_init "$ZH/.nix-profile/bin:/usr/bin:/bin" | grep homebrew || true)"
rm -f "$starship_cache" "$FP/bin/starship"

section "nix-homebrew Macs: no ~/.Brewfile in charge"
init="$(sed "s#/opt/homebrew#$FP#g" "$REPO/zsh/conf.d/00-init.zsh")"
nix_brewfile="$TMP/store/00000000000000000000000000000000-Brewfile"
printf '%s\n' 'tap "homebrew/homebrew-core"' 'brew "bramstein/webfonttools/sfnt2woff"' 'brew "kimi-cli"' 'brew "trash"' \
  'cask "zed"' 'cask "battle-net"' 'cask "keepingyouawake"' 'mas "Xcode", id: 497799835' >"$nix_brewfile"
init_bundle_file() {
  env -i HOME="$ZH" PATH="$ZB:/usr/bin:/bin" HOMEBREW_BUNDLE_FILE="$nix_brewfile" TERM=dumb \
    zsh -f -c "$init
print -r -- \"\$HOMEBREW_BUNDLE_FILE\"" 2>/dev/null | tail -n 1
}
touch "$FP/.managed_by_nix_darwin"
t_eq "00-init.zsh leaves nix-darwin's HOMEBREW_BUNDLE_FILE alone" "$nix_brewfile" "$(init_bundle_file)"
rm "$FP/.managed_by_nix_darwin"
t_eq "00-init.zsh still points brew bundle at ~/.Brewfile elsewhere" "$ZH/.Brewfile" "$(init_bundle_file)"
rm -f "$ZH/.Brewfile"
env -i HOME="$ZH" PATH="$ZB:/usr/bin:/bin" FAKE_LOG="$LOGS" TERM=dumb zsh -f -c \
  "_nix_homebrew() { true }; HOMEBREW_BUNDLE_FILE=\$HOME/.Brewfile; source '$REPO/zsh/conf.d/15-brew.zsh'"
t_true "15-brew.zsh does not regenerate ~/.Brewfile on nix-homebrew Macs" test ! -e "$ZH/.Brewfile"
env -i HOME="$ZH" PATH="$ZB:/usr/bin:/bin" FAKE_LOG="$LOGS" TERM=dumb zsh -f -c \
  "_nix_homebrew() { false }; HOMEBREW_BUNDLE_FILE=\$HOME/.Brewfile; source '$REPO/zsh/conf.d/15-brew.zsh'"
t_grep "… and still does elsewhere" "$ZH/.Brewfile" 'brew "jq"'

section "update brew on nix-homebrew Macs: only what nix-darwin declares"
: >"$LOGS/ubrew.log"
zrun "_nix_homebrew() { true }; $UPD; update -y brew" HOMEBREW_BUNDLE_FILE="$nix_brewfile" NIX_STORE_DIR="$TMP/store" FAKE_BREW_PREFIX="$FP"
t_rc0 "update brew"
t_true "no brew update (the taps are read-only)" test -z "$(grep -x 'update' "$LOGS/ubrew.log" || true)"
t_true "no brew bundle (split Brewfiles)" test -z "$(grep '^bundle' "$LOGS/ubrew.log" || true)"
t_grep "the declared formula is upgraded using its tap" "$LOGS/ubrew.log" "upgrade --no-ask --formula -- bramstein/webfonttools/sfnt2woff"
t_grep "the other declared formula is also upgraded" "$LOGS/ubrew.log" "upgrade --no-ask --formula -- kimi-cli"
t_true "… and nothing else (git is Nix's now)" test -z "$(grep '^upgrade .*--formula.* git' "$LOGS/ubrew.log" || true)"
t_grep "the outdated declared casks are upgraded, manual installers skipped" "$LOGS/ubrew.log" "upgrade --no-ask --cask --greedy-auto-updates -- zed"
t_true "no manual installer runs" test -z "$(grep '^upgrade .*battle-net' "$LOGS/ubrew.log" || true)"
t_out "it points at update nix for newer versions" "update nix"
zrun "_nix_homebrew() { true }; $UPD; update -y brew" HOMEBREW_BUNDLE_FILE="$ZH/.Brewfile" NIX_STORE_DIR="$TMP/store" FAKE_BREW_PREFIX="$FP"
t_rc1 "without nix-darwin's Brewfile it fails instead of using ~/.Brewfile"

section "update brew: a failing brew outdated, or JSON it cannot read, fails the target"
for mac in nix-homebrew homebrew-only; do
  if [ "$mac" = nix-homebrew ]; then
    brew_env="_nix_homebrew() { true }" bundle="$nix_brewfile" current="All declared formulae up to date"
  else
    brew_env="_nix_homebrew() { false }" bundle="$ZH/.Brewfile" current="All casks up to date"
  fi
  : >"$LOGS/ubrew.log"
  zrun "$brew_env; $UPD; update -y brew" HOMEBREW_BUNDLE_FILE="$bundle" NIX_STORE_DIR="$TMP/store" FAKE_BREW_PREFIX="$FP" FAKE_BREW_OUTDATED_RC=7
  t_rc1 "$mac: brew outdated exits 7 → update brew fails"
  t_no_out "… instead of reporting everything current" "$current"
  t_out "… naming the failure" "brew outdated --cask exited 7"
  t_true "… and upgrades no cask" test -z "$(grep '^upgrade .*--cask' "$LOGS/ubrew.log" || true)"
  zrun "$brew_env; $UPD; update -y brew" HOMEBREW_BUNDLE_FILE="$bundle" NIX_STORE_DIR="$TMP/store" FAKE_BREW_PREFIX="$FP" FAKE_BREW_OUTDATED_JSON='<html>rate limited</html>'
  t_rc1 "$mac: JSON jq cannot read → update brew fails"
  t_no_out "… instead of reporting everything current" "$current"
  t_out "… naming it" "unreadable JSON"
done
: >"$LOGS/ubrew.log"
zrun "_nix_homebrew() { false }; $UPD; update -y brew" HOMEBREW_BUNDLE_FILE="$ZH/.Brewfile" FAKE_BREW_PREFIX="$FP"
t_rc0 "update brew on a Homebrew-only Mac"
t_grep "… includes outdated packages absent from the Brewfile" "$LOGS/ubrew.log" "upgrade --no-ask --formula -- git"
t_true "… upgrades named items only" test -z "$(grep -x 'bundle' "$LOGS/ubrew.log" || true)"

section "nix-guard: Homebrew and Stow steps stop where nix-darwin owns them"
GH="$TMP/guardhome" GB="$TMP/guardbin" HMF="$TMP/store/11111111111111111111111111111111-home-manager-files"
mkdir -p "$GH/.dotfiles/brew" "$GH/.config" "$GB" "$HMF/.config" "$TMP/linuxbin"
for tool in stow brew just make; do
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s/guard-%s.log"\n' "$LOGS" "$tool" >"$GB/$tool"
  chmod +x "$GB/$tool"
done
printf '#!/usr/bin/env bash\necho Linux\n' >"$TMP/linuxbin/uname"
chmod +x "$TMP/linuxbin/uname"
echo 'brew "jq"' >"$GH/.dotfiles/brew/Brewfile.10-test"
REAL_JUST="$(command -v just)" REAL_MAKE="$(command -v make)"
GENV=() # extra VAR=value for nix_guard and guarded
nix_guard() { # <kind> [package…] — DARWIN_REBUILD (exported: the fake) marks a nix-darwin Mac
  local kind="$1"
  shift
  set +e
  OUT="$(env HOME="$GH" NIX_STORE_DIR="$TMP/store" NIX_HOMEBREW_MARKER="$FP/.managed_by_nix_darwin" ${GENV[@]+"${GENV[@]}"} \
    "$SH" "$REPO/_lib/nix-guard.sh" "$kind" "just test" "$@" 2>&1)"
  RC=$?
  set -e
}
nix_guard stow
t_rc0 "stow steps pass on a Homebrew + Stow Mac"
nix_guard brew
t_rc0 "brew steps pass on a Homebrew + Stow Mac"
touch "$FP/.managed_by_nix_darwin"
nix_guard brew
t_rc1 "brew steps stop on nix-homebrew Macs"
t_out "… pointing at homebrew.nix" "nix/modules/darwin/workstation/homebrew.nix"
ln -s "$HMF/.zshrc" "$GH/.zshrc"
ln -s "$HMF/.config/nvim" "$GH/.config/nvim"
nix_guard stow
t_rc1 "stow steps stop where Home Manager owns the dotfile links"
t_out "… pointing at the link table" "my.dotfiles.links"
nix_guard stow zsh
t_rc1 "a package with a path Home Manager links is refused"
t_out "… naming the path" "Home Manager links ~/.zshrc (zsh)"
nix_guard stow nvim
t_rc1 "… a directory Home Manager links whole too"
t_out "… named" "Home Manager links ~/.config/nvim (nvim)"
nix_guard stow obsidian
t_rc0 "a package Home Manager links nothing of (obsidian) may still be stowed"
nix_guard stow obsidian zsh
t_rc1 "… but not together with one it does"
GENV=(DARWIN_REBUILD=/nonexistent)
nix_guard stow zsh
t_rc0 "no nix-darwin: a Home Manager profile of its own does not block Stow"
GENV=(PATH="$TMP/linuxbin:$PATH")
nix_guard stow zsh
t_rc0 "Linux: a Home Manager profile does not block Stow"
GENV=()
mkdir -p "$GH/.local/state/stow-to-hm" && : >"$GH/.local/state/stow-to-hm/pikachu.journal"
nix_guard stow obsidian
t_rc1 "stow steps stop while a handover is unfinished, whatever the package"
rm "$GH/.local/state/stow-to-hm/pikachu.journal"
guarded() { # <tool> <target> [make flags…] — the real just/make on <target>, fakes for all they could call
  local tool="$1" target="$2" bin
  shift 2
  bin="$REAL_JUST"
  [ "$tool" = just ] || bin="$REAL_MAKE"
  : >"$LOGS/guard-stow.log"
  : >"$LOGS/guard-brew.log"
  set +e
  if [ "$tool" = just ]; then
    OUT="$(env -u CI HOME="$GH" PATH="$GB:$PATH" NIX_STORE_DIR="$TMP/store" NIX_HOMEBREW_MARKER="$FP/.managed_by_nix_darwin" \
      ${GENV[@]+"${GENV[@]}"} "$bin" -f "$REPO/justfile" "$target" 2>&1 </dev/null)"
  else
    OUT="$(env -u CI HOME="$GH" PATH="$GB:$PATH" NIX_STORE_DIR="$TMP/store" NIX_HOMEBREW_MARKER="$FP/.managed_by_nix_darwin" \
      ${GENV[@]+"${GENV[@]}"} "$bin" -s "$@" -f "$REPO/Makefile" "$target" 2>&1 </dev/null)"
  fi
  RC=$?
  set -e
}
for tool in just make; do
  for target in link zsh nvim claude unlink; do
    guarded "$tool" "$target"
    t_rc1 "$tool $target stops after the cutover"
    t_out "… saying why" "Home Manager"
    t_true "… before stow ran" test ! -s "$LOGS/guard-stow.log"
  done
  guarded "$tool" obsidian
  t_rc0 "$tool obsidian still stows (Home Manager links nothing of it)"
  t_grep "… stow ran for it" "$LOGS/guard-stow.log" "obsidian"
  for target in brew-install brew-tap brew-trust install update; do
    guarded "$tool" "$target"
    t_rc1 "$tool $target stops on nix-homebrew Macs"
    t_true "… before brew ran" test ! -s "$LOGS/guard-brew.log"
  done
  rm -f "$GH/.Brewfile"
  GENV=(HOMEBREW_BUNDLE_FILE="$nix_brewfile")
  guarded "$tool" brew-check
  t_rc0 "$tool brew-check reads nix-darwin's Brewfile on nix-homebrew Macs"
  t_grep "… with brew bundle check" "$LOGS/guard-brew.log" "bundle check --file=$nix_brewfile"
  t_true "… and regenerates no ~/.Brewfile" test ! -e "$GH/.Brewfile"
  GENV=()
  guarded "$tool" brew-check
  t_rc1 "$tool brew-check fails when nix-darwin's Brewfile is not found (no ~/.Brewfile instead)"
  t_true "… before brew ran" test ! -s "$LOGS/guard-brew.log"
done
rm "$FP/.managed_by_nix_darwin"
for tool in just make; do
  rm -f "$GH/.Brewfile"
  guarded "$tool" brew-check
  t_rc0 "$tool brew-check on a Homebrew-only Mac"
  t_grep "… regenerates ~/.Brewfile from the split Brewfiles" "$GH/.Brewfile" 'brew "jq"'
  t_grep "… and checks it (brew expands the ~)" "$LOGS/guard-brew.log" "bundle check --file=~/.Brewfile"
done
touch "$FP/.managed_by_nix_darwin"
# all: install, link and the macOS step (settings, Dock, Touch ID) one after another, each only
# once the one before went through — under make -k (and -j) too, which would go on past a refused
# prerequisite. Before the cutover only install is refused (Stow still links): the case where
# make -k used to run both Stow recipes anyway.
mkdir -p "$GH/.dotfiles/_macOS"
for f in settings.sh dock.sh touchid-sudo.sh; do
  printf 'echo %s >>"%s/macos-steps.log"\n' "$f" "$LOGS" >"$GH/.dotfiles/_macOS/$f"
done
: >"$LOGS/macos-steps.log"
for when in "after the cutover" "before the cutover"; do
  [ "$when" = "after the cutover" ] || rm "$GH/.zshrc" "$GH/.config/nvim"
  guarded just all
  t_rc1 "just all stops on a nix-homebrew Mac ($when)"
  t_true "… before Stow ran" test ! -s "$LOGS/guard-stow.log"
  t_true "… and before the macOS settings, Dock and Touch ID" test ! -s "$LOGS/macos-steps.log"
  guarded make all -k
  t_rc1 "make -k all stops too ($when)"
  t_true "… before Stow ran (nothing goes on past the refused install)" test ! -s "$LOGS/guard-stow.log"
  t_true "… and before the macOS settings, Dock and Touch ID" test ! -s "$LOGS/macos-steps.log"
  guarded make all -k -j4
  t_rc1 "make -k -j4 all stops too ($when)"
  t_true "… before Stow ran" test ! -s "$LOGS/guard-stow.log"
  t_true "… and before the macOS settings" test ! -s "$LOGS/macos-steps.log"
done
rm "$FP/.managed_by_nix_darwin"
GENV=(DARWIN_REBUILD=/nonexistent) # a Homebrew + Stow Mac has no nix-darwin either
for tool in just make; do
  : >"$LOGS/macos-steps.log"
  guarded "$tool" all -k
  t_rc0 "$tool all on a Homebrew + Stow Mac"
  t_eq "… applies the macOS settings, Dock and Touch ID after install and link" \
    "settings.sh dock.sh touchid-sudo.sh" "$(tr '\n' ' ' <"$LOGS/macos-steps.log" | sed 's/ $//')"
  t_grep "… after brew bundle ran" "$LOGS/guard-brew.log" "bundle --file=-"
done
GENV=()

# The legacy macOS scripts write back settings nix-darwin owns (and sudo_local is a store link
# there): every entry point refuses on a nix-darwin Mac.
: >"$TMP/fake-darwin-rebuild" && chmod +x "$TMP/fake-darwin-rebuild"
GENV=(DARWIN_REBUILD="$TMP/fake-darwin-rebuild")
for tool in just make; do
  for target in macos dock touchid-sudo; do
    : >"$LOGS/macos-steps.log"
    guarded "$tool" "$target"
    t_rc1 "$tool $target refuses on a nix-darwin Mac"
    t_true "… before any _macOS script ran" test ! -s "$LOGS/macos-steps.log"
  done
done
GENV=()
touch "$FP/.managed_by_nix_darwin"
ln -s "$HMF/.zshrc" "$GH/.zshrc"
ln -s "$HMF/.config/nvim" "$GH/.config/nvim"
: >"$LOGS/guard-just.log"
set +e
OUT="$(env HOME="$GH" PATH="$GB:$PATH" NIX_STORE_DIR="$TMP/store" NIX_HOMEBREW_MARKER="$FP/.managed_by_nix_darwin" \
  "$SH" "$REPO/install.sh" 2>&1 </dev/null)"
RC=$?
set -e
t_rc1 "install.sh stops on a nix-darwin Mac"
t_out "… pointing at the flake" "This Mac follows the flake"
t_true "… before just ran" test ! -s "$LOGS/guard-just.log"
: >"$LOGS/guard-stow.log"
set +e
OUT="$(env HOME="$GH" PATH="$GB:$PATH" NIX_STORE_DIR="$TMP/store" "$SH" "$REPO/_install/claude.sh" 2>&1 </dev/null)"
RC=$?
set -e
t_out "claude.sh skips the claude stow package where Home Manager owns the links" "skipping the claude stow package"
t_true "… stow never ran (no ~/mcp-servers.json)" test ! -s "$LOGS/guard-stow.log"
t_true "… and still copies settings.json" test -f "$GH/.claude/settings.json"
rm -f "$FP/.managed_by_nix_darwin"

# ── Font casks ───────────────────────────────────────────────────────────
section "retire-font-casks: exactly the superseded casks, only with their Nix fonts in place"
RFC="$REPO/_install/retire-font-casks.sh"
t_eq "the script knows the casks of brew/Brewfile.88-fonts" \
  "$(sed -n 's/^cask "\([^"]*\)".*/\1/p' "$REPO/brew/Brewfile.88-fonts" | LC_ALL=C sort)" "$("$SH" "$RFC" --list | LC_ALL=C sort)"
for cask in $("$SH" "$RFC" --list); do
  t_grep "fonts.nix names the replacement of $cask" "$REPO/nix/modules/darwin/workstation/fonts.nix" "# $cask"
done
NF="$TMP/nixfonts"
mkdir -p "$NF/abc-fira-code/share/fonts/truetype" "$NF/def-lilex/share/fonts/truetype"
: >"$NF/abc-fira-code/share/fonts/truetype/FiraCode-VF.ttf"
: >"$NF/def-lilex/share/fonts/truetype/LilexNerdFont-Regular.ttf"
rfc() { # [args…] — with the fake brew; installed casks from FAKE_BREW_CASKS
  : >"$LOGS/ubrew.log"
  set +e
  OUT="$(env PATH="$FP/bin:$PATH" NIX_FONTS_DIR="$NF" NIX_HOMEBREW_MARKER="$FP/.managed_by_nix_darwin" \
    FAKE_BREW_CASKS="font-fira-code font-lilex-nerd-font font-ubuntu zed" "$SH" "$RFC" "$@" 2>&1 </dev/null)"
  RC=$?
  set -e
}
rfc --dry-run
t_rc1 "refused on a Homebrew-only Mac (the casks are its fonts)"
t_true "… without uninstalling" test -z "$(grep '^uninstall' "$LOGS/ubrew.log" || true)"
touch "$FP/.managed_by_nix_darwin"
rfc --dry-run
t_rc0 "--dry-run on a nix-homebrew Mac"
t_out "a cask whose Nix font is there goes" "uninstall  font-fira-code"
t_out "… the Lilex one too" "uninstall  font-lilex-nerd-font"
t_out "a cask whose Nix font is missing stays" "keep       font-ubuntu"
t_out "casks that are not installed are listed as gone" "gone       font-open-sans"
t_true "--dry-run uninstalls nothing" test -z "$(grep '^uninstall' "$LOGS/ubrew.log" || true)"
rfc --yes
t_rc0 "--yes"
t_eq "exactly the superseded, replaced casks are uninstalled" "uninstall --cask font-fira-code font-lilex-nerd-font" "$(grep '^uninstall' "$LOGS/ubrew.log")"
rm -f "$FP/.managed_by_nix_darwin"

# ── Stow ignore lists of the real packages ───────────────────────────────
section "Stow ignore lists of the real packages match the Home Manager table"
fake="$TMP/ignore-home"
mkdir -p "$fake/.config/btop/themes" "$fake/.config/zed"
planned="$(HOME="$fake" "$STOW_BIN" -n -v -d "$REPO" -t "$fake" zsh zed 2>&1 | sed -n 's/^LINK: \([^=]*\) => .*/\1/p' | LC_ALL=C sort)"
planned_has() { printf '%s\n' "$planned" | grep -qxF -- "$1"; }
planned_lacks() { ! planned_has "$1"; }
for flavor in frappe latte macchiato mocha; do
  t_true "Stow links btop's $flavor theme (zsh ignores only its own themes/)" planned_has ".config/btop/themes/catppuccin_$flavor.theme"
done
t_true "Stow links Zed's settings file by file" planned_has .config/zed/settings.json
for p in themes conf.d functions README.md AGENTS.md; do
  t_true "Stow leaves ~/$p alone" planned_lacks "$p"
done

echo
echo "==> $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
