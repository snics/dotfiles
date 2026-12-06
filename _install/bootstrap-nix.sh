#!/usr/bin/env bash
# bootstrap-nix — turn a freshly set-up Mac into a fleet host (nix-darwin + home-manager).
#
# Runs ON the new Mac, as its admin user (not root), right after the macOS setup assistant.
# Register the host on the workstation first (`just host-add …`, commit, push): the Mac only
# pulls its configuration and needs no GitHub write access.
#
#   curl -fsSL https://raw.githubusercontent.com/snics/dotfiles/master/_install/bootstrap-nix.sh | bash -s -- <host>
#   bash ~/.dotfiles/_install/bootstrap-nix.sh <host>          # from an existing checkout
#
# Usage: bootstrap-nix.sh <host> [--branch <branch>] [--repo <url>] [--local]
#   --branch <b>  branch to clone/track (default: master; an existing clone keeps its branch)
#   --repo <url>  repository to clone (default: https://github.com/snics/dotfiles)
#   --local       use ~/.dotfiles as it is: no git, flake ref path: (Tart lab, rsynced tree)
#
# Idempotent — on a bootstrapped Mac it just switches again:
#   1. preflight: macOS on Apple Silicon, not root, sudo
#   2. Xcode Command Line Tools (headless via softwareupdate, Apple's dialog as fallback)
#   3. clone or fast-forward ~/.dotfiles, check <host> is in nix/hosts/hosts.toml
#   4. Nix with the official installer (_install/nix.sh)
#   5. darwin-rebuild switch with the darwin-rebuild pinned for the host's channel
#   6. print the host's age key (for `just host-register`) and the next steps
#
# Written for /bin/bash 3.2 (a fresh Mac has nothing newer). Everything runs inside main(),
# so a truncated `curl | bash` download executes nothing.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bootstrap-nix.sh <host> [--branch <branch>] [--repo <url>] [--local]

  curl -fsSL https://raw.githubusercontent.com/snics/dotfiles/master/_install/bootstrap-nix.sh | bash -s -- <host>

  --branch <b>  branch to clone/track (default: master; an existing clone keeps its branch)
  --repo <url>  repository to clone (default: https://github.com/snics/dotfiles)
  --local       use ~/.dotfiles as it is: no git, flake ref path: (Tart lab)
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }
info() { echo "==> $*"; }

HOST=""
BRANCH=""
REPO_URL="https://github.com/snics/dotfiles"
REPO_GIVEN=0
LOCAL=0
DOTFILES="$HOME/.dotfiles"
NIX=/nix/var/nix/profiles/default/bin/nix
NIXF=(--extra-experimental-features 'nix-command flakes')
NAME_RE='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
FLAKE=""
ROLE="" CHANNEL="" FEATURES="" REBUILD_PKG="" HOST_AGE=""
REGISTRY_UNKNOWN=0 # the registry check before Nix could not tell: Nix's evaluation decides
KEEPALIVE_PID=""

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --branch) [ $# -ge 2 ] || die "--branch needs a value"; BRANCH="$2"; shift 2 ;;
      --branch=*) BRANCH="${1#*=}"; shift ;;
      --repo) [ $# -ge 2 ] || die "--repo needs a value"; REPO_URL="$2"; REPO_GIVEN=1; shift 2 ;;
      --repo=*) REPO_URL="${1#*=}"; REPO_GIVEN=1; shift ;;
      --local) LOCAL=1; shift ;;
      -h | --help) usage; exit 0 ;;
      -*) usage >&2; die "unknown option $1" ;;
      *) [ -z "$HOST" ] || die "one host only (got '$HOST' and '$1')"; HOST="$1"; shift ;;
    esac
  done
  if [ -z "$HOST" ]; then usage >&2; exit 1; fi
  [[ "$HOST" =~ $NAME_RE ]] || die "invalid host name '$HOST' (^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$)"
}

# ── 1. preflight ─────────────────────────────────────────────────────────
preflight() {
  [ "$(uname -s)" = Darwin ] || die "macOS only"
  [ "$(uname -m)" = arm64 ] || die "Apple Silicon only (uname -m: $(uname -m); a Rosetta shell? open a native one)"
  [ "$(id -u)" -ne 0 ] || die "run this as the Mac's admin user, not as root — it calls sudo itself"
  info "Bootstrapping $HOST as $(id -un) — sudo asks for the password once"
  # `sudo -n true` first: with a NOPASSWD rule (lab VMs, re-runs over SSH) there is nothing to
  # ask, and `sudo -v` would still demand a password unless every sudoers entry is NOPASSWD.
  sudo -n true 2>/dev/null || sudo -v || die "sudo failed — $(id -un) must be an administrator"
  # Keep the sudo timestamp fresh: the Nix install and the first switch take a while.
  (while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done) >/dev/null 2>&1 &
  KEEPALIVE_PID=$!
  trap 'kill "$KEEPALIVE_PID" 2>/dev/null || true' EXIT
}

# ── 2. Command Line Tools ────────────────────────────────────────────────
clt_ready() {
  local dir
  dir="$(/usr/bin/xcode-select -p 2>/dev/null)" || return 1
  [ -x "$dir/usr/bin/git" ]
}

install_clt() {
  local flag=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress label=""
  if clt_ready; then
    info "Command Line Tools present ($(/usr/bin/xcode-select -p))"
    return 0
  fi
  info "Installing the Xcode Command Line Tools (softwareupdate, headless)…"
  # This placeholder makes softwareupdate list the on-demand CLT package (same as Homebrew).
  sudo /usr/bin/touch "$flag"
  label="$(/usr/sbin/softwareupdate -l 2>/dev/null | grep -B 1 -E 'Command Line Tools' |
    awk -F'*' '/^ *\*/ { print $2 }' | sed -e 's/^ *Label: //' -e 's/^ *//' |
    grep -iv beta | sort -V | tail -n 1)" || label=""
  if [ -n "$label" ]; then
    info "softwareupdate -i \"$label\""
    sudo /usr/sbin/softwareupdate -i "$label" || warn "softwareupdate could not install $label"
  else
    warn "softwareupdate offers no Command Line Tools package"
  fi
  sudo /bin/rm -f "$flag"
  if ! clt_ready; then
    warn "the headless install did not work — opening Apple's installer dialog instead"
    /usr/bin/xcode-select --install >/dev/null 2>&1 || true
    info "Click Install in the dialog on this Mac's screen (Screen Sharing works); waiting up to 60 min…"
    for _ in $(seq 1 360); do
      if clt_ready; then break; fi
      sleep 10
    done
    clt_ready || die "the Command Line Tools are still missing — install them (xcode-select --install) and re-run"
  fi
  sudo /usr/bin/xcode-select --switch /Library/Developer/CommandLineTools 2>/dev/null || true
  clt_ready || die "the Command Line Tools are installed, but xcode-select -p has no git"
  info "Command Line Tools ready"
}

# ── 3. ~/.dotfiles ───────────────────────────────────────────────────────
sync_repo() {
  local origin current
  if [ "$LOCAL" -eq 1 ]; then
    [ -f "$DOTFILES/nix/flake.nix" ] || die "--local: $DOTFILES/nix/flake.nix not found (sync the tree first)"
    info "Using $DOTFILES as it is (--local)"
    FLAKE="path:$DOTFILES/nix"
    return 0
  fi
  if [ -d "$DOTFILES/.git" ]; then
    origin="$(git -C "$DOTFILES" remote get-url origin 2>/dev/null || true)"
    if [ "$REPO_GIVEN" -eq 1 ] && [ "$origin" != "$REPO_URL" ]; then
      warn "$DOTFILES tracks ${origin:-no origin}, not $REPO_URL — keeping it"
    fi
    current="$(git -C "$DOTFILES" symbolic-ref --quiet --short HEAD || true)"
    if [ -n "$BRANCH" ] && [ "$BRANCH" != "$current" ]; then
      info "Switching $DOTFILES to $BRANCH"
      git -C "$DOTFILES" fetch origin
      git -C "$DOTFILES" switch "$BRANCH" || die "cannot switch $DOTFILES to $BRANCH (local changes?)"
    fi
    info "Fast-forwarding $DOTFILES"
    git -C "$DOTFILES" pull --ff-only ||
      die "cannot fast-forward $DOTFILES (local changes or commits?) — sort it out by hand, then re-run"
  elif [ -e "$DOTFILES" ]; then
    die "$DOTFILES exists but is not a git clone — move it away (or use --local)"
  else
    info "Cloning $REPO_URL (${BRANCH:-master}) to $DOTFILES"
    git clone --branch "${BRANCH:-master}" "$REPO_URL" "$DOTFILES"
  fi
  # A directory inside a git repo is a git+file flake: only committed files count.
  FLAKE="$DOTFILES/nix"
}

not_registered() {
  local where="the checkout"
  if [ "$LOCAL" -eq 0 ]; then where="branch $(git -C "$DOTFILES" symbolic-ref --quiet --short HEAD || echo HEAD)"; fi
  die "$HOST is not in nix/hosts/hosts.toml ($where). Register it on the workstation first —" \
    "just host-add $HOST server $(id -un) <features>, commit, push — then re-run this script."
}

# Before Nix is installed: the registry is TOML ([host], ["host"], ['host'], escapes), read by
# fleet_registry.py — with tomllib, or on the Command Line Tools' Python 3.9 (installed in step 2)
# by its strict subset reader. When neither can tell (exit 3, no Python, no helper), the check
# moves to Nix's own evaluation of the registry right after the install (evaluate_host).
check_registered() {
  local toml="$DOTFILES/nix/hosts/hosts.toml" helper="$DOTFILES/_install/fleet_registry.py" py rc
  [ -f "$toml" ] || die "$toml not found — is $DOTFILES the dotfiles repository?"
  if [ -f "$helper" ]; then
    for py in /usr/bin/python3 python3; do
      command -v "$py" >/dev/null 2>&1 || continue
      rc=0
      "$py" "$helper" --root "$DOTFILES" exists "$HOST" >/dev/null 2>&1 || rc=$?
      case "$rc" in
        0) return 0 ;;
        1) not_registered ;;
      esac
    done
  fi
  REGISTRY_UNKNOWN=1
  warn "cannot read nix/hosts/hosts.toml before Nix is installed (no Python >= 3.11 here, or TOML the fallback does not read) — Nix checks $HOST right after the install"
}

# ── 4. Nix ───────────────────────────────────────────────────────────────
install_nix() {
  if [ -x /run/current-system/sw/bin/nix ]; then
    NIX=/run/current-system/sw/bin/nix
    info "Nix (managed by nix-darwin): $("$NIX" --version)"
    return 0
  fi
  NIX_INSTALL_NO_CONFIRM=1 bash "$DOTFILES/_install/nix.sh"
  [ -x "$NIX" ] || die "no Nix at $NIX after the installer — see its output above"
}

host_attr() { "$NIX" "${NIXF[@]}" eval --raw "$FLAKE#lib.hosts.$HOST.$1"; }

evaluate_host() {
  local user known
  info "Reading lib.hosts.$HOST from the flake (the first evaluation downloads the inputs)"
  if [ "$REGISTRY_UNKNOWN" -eq 1 ]; then
    known="$("$NIX" "${NIXF[@]}" eval --raw "$FLAKE#lib.hosts" --apply "h: if builtins.hasAttr \"$HOST\" h then \"yes\" else \"no\"")" ||
      die "cannot evaluate $FLAKE#lib.hosts — see the error above"
    [ "$known" = yes ] || not_registered
  fi
  CHANNEL="$(host_attr channel)" || die "cannot evaluate $FLAKE#lib.hosts.$HOST — see the error above"
  ROLE="$(host_attr role)"
  user="$(host_attr user)"
  FEATURES="$("$NIX" "${NIXF[@]}" eval --raw "$FLAKE#lib.hosts.$HOST.features" --apply 'builtins.concatStringsSep " "')"
  [ "$user" = "$(id -un)" ] ||
    die "the registry gives $HOST the user '$user', but this is '$(id -un)' — log in as $user, or fix the registry"
  case "$CHANNEL" in
    stable) REBUILD_PKG=darwin-rebuild-stable ;;
    unstable) REBUILD_PKG=darwin-rebuild ;;
    *) die "unknown channel '$CHANNEL' for $HOST" ;;
  esac
}

# ── 5. switch ────────────────────────────────────────────────────────────
switch_system() {
  local log rc
  log="$(mktemp "${TMPDIR:-/tmp}/bootstrap-nix.XXXXXX")"
  if [ -x /run/current-system/sw/bin/darwin-rebuild ]; then
    info "nix-darwin is active — switching with /run/current-system/sw/bin/darwin-rebuild"
    set -- sudo -H /run/current-system/sw/bin/darwin-rebuild switch --flake "$FLAKE#$HOST"
  else
    info "First switch with $REBUILD_PKG (channel $CHANNEL) — this takes a while"
    set -- sudo -H "$NIX" "${NIXF[@]}" run "$FLAKE#$REBUILD_PKG" -- switch --flake "$FLAKE#$HOST"
  fi
  set +e
  "$@" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  set -e
  if [ "$rc" -ne 0 ]; then
    # nix-darwin refuses to overwrite /etc files with unknown content ("Unexpected files in
    # /etc"). It moves the Nix installer's own files aside by itself; anything else is listed.
    if grep -qE 'Unexpected files in /etc|before-nix-darwin' "$log"; then
      {
        echo
        echo "nix-darwin will not overwrite these /etc files it does not know. Check each for"
        echo "anything you still need, move it aside, then re-run this script:"
        grep -oE '^[[:space:]]+/etc/[^[:space:]]+' "$log" | sort -u | while read -r f; do
          echo "    sudo mv $f $f.before-nix-darwin"
        done
        echo
      } >&2
    fi
    die "darwin-rebuild switch failed (exit $rc) — full log: $log"
  fi
  rm -f "$log"
}

# ── 6. host age key + next steps ─────────────────────────────────────────
host_age_key() {
  local pub=/etc/ssh/ssh_host_ed25519_key.pub py
  if [ ! -f "$pub" ]; then
    # sops-nix decrypts this host's secrets with /etc/ssh/ssh_host_ed25519_key.
    info "Generating the SSH host keys (ssh-keygen -A)"
    sudo /usr/bin/ssh-keygen -A >/dev/null
  fi
  # The CLT's Python 3.9 is enough: age-from-ssh needs nothing newer.
  for py in /usr/bin/python3 python3; do
    command -v "$py" >/dev/null 2>&1 || continue
    if HOST_AGE="$("$py" "$DOTFILES/_install/fleet_registry.py" age-from-ssh --one "$pub" 2>/dev/null)"; then
      [ -z "$HOST_AGE" ] || return 0
    fi
  done
  HOST_AGE=""
  warn "could not derive the host's age key here — just host-register $HOST scans it from the workstation"
}

next_steps() {
  local n=1 user
  user="$(id -un)"
  step() { printf '  %d. %s\n' "$n" "$1"; n=$((n + 1)); }
  echo
  info "$HOST is bootstrapped (role $ROLE, channel $CHANNEL, features: ${FEATURES:-none})"
  cat <<EOF

Host age key (from /etc/ssh/ssh_host_ed25519_key.pub):

    ${HOST_AGE:-<unknown — just host-register $HOST scans it>}

EOF
  if [ "$ROLE" = server ]; then
    echo "Next, on the workstation (dotfiles checkout):"
    step "just host-register $HOST <address>   (this Mac's LAN IP or Bonjour name; the key must match the one above)"
    case " $FEATURES " in *" nod "*) step "just nod-secrets $HOST            (Nod's .env: token, vault key, Postgres password)" ;; esac
    step "just tailscale-authkey $HOST      (optional: headless Tailscale login)"
    step "git add nix .sops.yaml && git commit && git push"
    step "just deploy $HOST <address>           (the address again until the Mac is on the tailnet)"
    cat <<EOF

Then on this Mac, once (runbook: ~/.dotfiles/_docs/mac-mini-server.md):
  - System Settings → Users & Groups → automatically log in as $user (FileVault stays off)
  - sign-ins: Tailscale (sudo tailscale up, unless an auth key was stored), Claude Code per
    T3 account, Codex, T3 Code pairing, Nod (ChatGPT, Telegram)
  - bash ~/.dotfiles/_install/claude.sh; bash ~/.dotfiles/_install/t3.sh
EOF
  else
    # Workstations switch locally (just nix-switch); fleet-apply and deploy are for servers.
    cat <<EOF
Next, on this Mac (runbook: ~/.dotfiles/_docs/workstation-cutover.md):
  - casks deferred for this first switch (my.homebrew.deferredCasks in nix/hosts/$HOST.nix):
    empty the list, commit, then: just nix-switch
  - the dotfile links stay with Stow until: just stow-to-hm
EOF
  fi
  cat <<EOF

Open a new terminal for the new environment. Re-running this script just switches again.
EOF
}

main() {
  parse_args "$@"
  preflight
  install_clt
  sync_repo
  check_registered
  install_nix
  evaluate_host
  switch_system
  host_age_key
  next_steps
}

# stdin is /dev/null: under `curl | bash` it is the script itself, which nothing may consume.
# `; exit` on the same line: bash never reads past this line, even if a pull changed the file.
main "$@" </dev/null; exit
