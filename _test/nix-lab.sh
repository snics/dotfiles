#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2029
# nix-lab — a persistent Tart macOS VM for developing and testing the nix/ flake.
#
# The lab VM mimics a freshly set-up Mac: the official Nix installer
# (NixOS/nix-installer) is installed, the repo is rsynced to ~/.dotfiles
# (without .git, so the flake is evaluated as a `path:` flake), and
# nix-darwin is applied with a real `darwin-rebuild switch` — over SSH,
# exactly like `just deploy` will do it for a Mac mini.
#
# Limits: the lab cannot run Colima/Lima (no nested virtualisation on
# M1/M2 hosts) and has no FileVault, Secure Enclave or real power events.
#
# Usage: _test/nix-lab.sh <command> [args]
#   up                 create (if needed) and boot the VM, install Nix
#   snapshot           save the current VM as the pristine base (after `up`)
#   reset              recreate the VM from the pristine base (fresh Mac + Nix)
#   rebrew             put the image's official Homebrew (with third-party taps) back, so the
#                      next workstation switch rehearses nix-homebrew's migration (after reset)
#   sync               rsync the working tree into the VM (~/.dotfiles)
#   ssh [cmd...]       open a shell or run a command in the VM
#   switch [host]      sync + darwin-rebuild switch (default host: lab-mini)
#   bootstrap [host]   sync + _install/bootstrap-nix.sh --local in the VM (default: lab-mini)
#   build [host]       sync + build the system closure without activating
#   lock               sync + `nix flake lock`, copy flake.lock back to the repo
#   update             sync + `nix flake update`, copy flake.lock back to the repo
#   check              sync + `nix flake check` (evaluates every host)
#   verify [host]      run _test/lab-checks/*.sh against the VM (default: lab-mini); files
#                      read $ROLE (server|workstation) and return early when they don't apply
#   stow-rehearsal [host] [--rollback] [--fold] [--fail-switch] [--fail-takeover] [--kill-switch]
#                  [--fail-rerun]
#                      rehearse pikachu's Stow → Home Manager cutover (default: lab-workstation):
#                      sync, stow the packages like pikachu, switch, prove that a manageLinks = true
#                      switch over the Stow links stops before it changes anything, then
#                      _install/stow-to-hm.sh (it switches itself) and a plain switch after it;
#                      --rollback also hands the links back and compares them; --fold lets Stow fold
#                      ~/.config/btop; --fail-switch breaks each direction's first switch (an unknown
#                      /etc/zshrc) and checks the undo or the pending journal, then the retry;
#                      --fail-takeover kills a cutover after stow -D, then rolls it back through a
#                      broken switch (pending, though the system from before is active) and again;
#                      --kill-switch SIGKILLs the cutover during its switch: the switch must keep the
#                      lock (a rollback is refused) until its activation exits, the next run finishes;
#                      --fail-rerun reruns the cutover for a stray Stow link through a broken switch
#                      (pending, though its system is active already), then again.
#                      Needs a VM before its cutover (reset); then: verify <host>
#   status | stop | destroy
#
# Requires: tart, rsync, ssh-keygen. Apple Silicon host.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VM="${NIX_LAB_VM:-nix-lab}"
# Every lab VM (nix-lab, nix-lab-ws, …) starts from the same pristine "fresh Mac + Nix" image.
BASE="${NIX_LAB_BASE:-nix-lab-base}"
# macOS 27 (Golden Gate): what pikachu and new Mac minis run. TART_IMAGE=…/macos-tahoe-base:latest for 26.
IMAGE="${TART_IMAGE:-ghcr.io/cirruslabs/macos-golden-gate-base:latest}"
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/nix-lab"
KEY="$STATE_DIR/id_ed25519"
LOG="$STATE_DIR/$VM.log"
GUEST_USER="admin"
GUEST_REPO=".dotfiles"
NIX="/nix/var/nix/profiles/default/bin/nix"

mkdir -p "$STATE_DIR"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

command -v tart >/dev/null || die "tart not found (see brew/Brewfile.50-containers)"
[[ "$(uname -m)" == "arm64" ]] || die "Tart requires Apple Silicon"

# One JSON object per VM; key order is not stable, so match the object first.
# (Avoid `tart list | grep -q`: it dies of SIGPIPE under pipefail.)
vm_obj() { tart list --format json | tr -d '\n' | grep -o '{[^}]*}' | grep -E "\"Name\" *: *\"$1\"" || true; }
vm_exists() { [[ -n "$(vm_obj "$1")" ]]; }
vm_running() { [[ "$(vm_obj "$1")" =~ \"State\"\ *:\ *\"running\" ]]; }

SSH_OPTS=(-i "$KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR -o ConnectTimeout=10 -o ServerAliveInterval=30 -o ServerAliveCountMax=20)

vm_ip() {
  local ip=""
  for _ in $(seq 1 90); do
    ip="$(tart ip "$VM" 2>/dev/null || true)"
    [[ -n "$ip" ]] && { echo "$ip"; return 0; }
    sleep 2
  done
  return 1
}

boot() {
  if vm_running "$VM"; then return 0; fi
  info "Booting $VM (headless)…"
  nohup tart run --no-graphics "$VM" >"$LOG" 2>&1 &
  disown || true
  vm_ip >/dev/null || die "VM did not get an IP (log: $LOG)"
  for _ in $(seq 1 60); do guest_agent_ok && return 0; sleep 3; done
  # A VM whose agent lost its binary (see keep_guest_agent) is still usable over SSH.
  if wait_ssh 2>/dev/null; then
    echo "WARNING: guest agent unreachable, continuing over SSH" >&2
    return 0
  fi
  die "guest agent unreachable"
}

# `tart exec` can hang forever when the guest agent is wedged; bound each probe to 10 s.
guest_agent_ok() {
  local pid _
  tart exec "$VM" true 2>/dev/null &
  pid=$!
  for _ in $(seq 1 10); do
    kill -0 "$pid" 2>/dev/null || { wait "$pid"; return; }
    sleep 1
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  return 1
}

authorize_key() {
  [[ -f "$KEY" ]] || ssh-keygen -t ed25519 -f "$KEY" -N "" -q -C "nix-lab"
  tart exec -i "$VM" sh -c 'k="$(cat)"; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; \
    grep -qxF "$k" ~/.ssh/authorized_keys || echo "$k" >> ~/.ssh/authorized_keys; \
    chmod 700 ~/.ssh; chmod 600 ~/.ssh/authorized_keys' < "$KEY.pub"
}

run() {
  local ip
  ip="$(vm_ip)" || die "no VM IP"
  /usr/bin/ssh "${SSH_OPTS[@]}" "$GUEST_USER@$ip" "$@"
}

wait_ssh() {
  for _ in $(seq 1 60); do run true 2>/dev/null && return 0; sleep 3; done
  die "SSH not reachable"
}

# launchd starts nix-daemon a few seconds after SSH answers; a switch right after boot would
# fail with "cannot connect to socket".
wait_nix_daemon() {
  for _ in $(seq 1 40); do
    run "$NIX store info >/dev/null 2>&1 || $NIX store ping >/dev/null 2>&1" 2>/dev/null && return 0
    sleep 3
  done
  die "nix-daemon not reachable in the VM"
}

# The cirruslabs images ship Homebrew and a few shell dotfiles; a fresh Mac mini has
# neither. Move them aside so the lab proves the shell and tools work from Nix alone
# and Home Manager meets an untouched home directory.
debrew() {
  keep_guest_agent
  run 'if [ -d /opt/homebrew ]; then sudo mv /opt/homebrew /opt/homebrew.lab-disabled; fi; sudo rm -f /etc/paths.d/homebrew
    for f in .zprofile .profile .gitconfig; do
      if [ -e "$HOME/$f" ] || [ -L "$HOME/$f" ]; then mv "$HOME/$f" "$HOME/$f.lab-image"; fi
    done'
}

# Tart's guest agent (`tart exec`, used by boot) is a Homebrew formula in the image. Copy the
# self-contained binary out of the prefix and point its launchd jobs at the copy, or the agent is
# gone after the next reboot once debrew has moved /opt/homebrew away.
keep_guest_agent() {
  run 'set -e
    agent=/usr/local/libexec/tart-guest-agent
    if [ ! -x "$agent" ]; then
      for src in /opt/homebrew/bin/tart-guest-agent /opt/homebrew.lab-disabled/bin/tart-guest-agent; do
        if [ -e "$src" ]; then sudo mkdir -p /usr/local/libexec; sudo cp -L "$src" "$agent"; break; fi
      done
    fi
    [ -x "$agent" ] || exit 0
    for plist in /Library/LaunchDaemons/org.cirruslabs.tart-guest-daemon.plist \
      /Library/LaunchAgents/org.cirruslabs.tart-guest-agent.plist; do
      [ -f "$plist" ] && sudo plutil -replace ProgramArguments.0 -string "$agent" "$plist"
    done'
}

cmd_up() {
  if ! vm_exists "$VM"; then
    if vm_exists "$BASE"; then
      info "Cloning $VM from pristine base $BASE"
      tart clone "$BASE" "$VM"
    else
      info "Cloning $IMAGE → $VM"
      tart clone "$IMAGE" "$VM"
      tart set "$VM" --cpu 6 --memory 12288 --disk-size 120
    fi
  fi
  boot
  authorize_key
  wait_ssh
  info "Passwordless sudo for $GUEST_USER (lab only)"
  run 'echo admin | sudo -S sh -c "echo \"admin ALL=(ALL) NOPASSWD: ALL\" > /etc/sudoers.d/admin-nopasswd" 2>/dev/null'
  # Only on the image's first boot: once nix-darwin is active, /opt/homebrew is nix-homebrew's
  # and the shell dotfiles are Home Manager's links.
  if run 'test -e /run/current-system' 2>/dev/null; then
    info "nix-darwin is active: leaving Homebrew and the home directory alone"
  else
    info "Removing the image's preinstalled Homebrew (a fresh Mac has none)"
    debrew
  fi
  info "Growing the APFS container to the full disk (no-op if already done)"
  run 'yes | sudo diskutil repairDisk disk0 >/dev/null 2>&1 || true; sudo diskutil apfs resizeContainer disk0s2 0 >/dev/null 2>&1 || true; df -h / | tail -1'
  if run "test -x $NIX" 2>/dev/null; then
    info "Nix already installed: $(run "$NIX --version")"
  else
    info "Installing Nix with the official installer (NixOS/nix-installer)"
    run 'curl -sSfL https://channels.nixos.org/nix-latest/nix-installer | sh -s -- install --no-confirm --enable-flakes'
    run "$NIX --version"
  fi
  wait_nix_daemon
  info "Lab ready. Next: $0 snapshot (once), then $0 switch"
}

cmd_snapshot() {
  vm_exists "$VM" || die "$VM does not exist"
  info "Stopping $VM to snapshot it as $BASE"
  tart stop "$VM" || true
  vm_exists "$BASE" && tart delete "$BASE"
  tart clone "$VM" "$BASE"
  boot
}

cmd_reset() {
  vm_exists "$BASE" || die "no pristine base ($BASE); run: $0 up && $0 snapshot"
  tart stop "$VM" 2>/dev/null || true
  vm_exists "$VM" && tart delete "$VM"
  tart clone "$BASE" "$VM"
  boot
  authorize_key
  wait_ssh
  debrew
  wait_nix_daemon
  info "Reset done — fresh Mac with Nix, nothing applied yet"
}

# The image's Homebrew is an official install with third-party taps in Library/Taps, like a
# MacBook before the cutover: `reset && rebrew && switch lab-workstation` rehearses autoMigrate.
cmd_rebrew() {
  boot
  authorize_key
  wait_ssh
  run 'set -e
    test -d /opt/homebrew.lab-disabled || { echo "no /opt/homebrew.lab-disabled (run reset first)" >&2; exit 1; }
    if [ -e /opt/homebrew ]; then echo "/opt/homebrew exists; run reset first" >&2; exit 1; fi
    sudo mv /opt/homebrew.lab-disabled /opt/homebrew
    printf "taps: "; ls /opt/homebrew/Library/Taps | tr "\n" " "; echo
    /opt/homebrew/bin/brew --version | head -1'
  info "Official Homebrew restored — next: $0 switch lab-workstation"
}

cmd_sync() {
  boot
  local ip
  ip="$(vm_ip)"
  info "Syncing $REPO → $GUEST_USER@$ip:~/$GUEST_REPO"
  rsync -a --delete --exclude '.git' --exclude '.direnv' --exclude 'result' --exclude 'result-*' \
    -e "/usr/bin/ssh ${SSH_OPTS[*]}" "$REPO/" "$GUEST_USER@$ip:$GUEST_REPO/"
}

flake_ref() { echo "path:/Users/$GUEST_USER/$GUEST_REPO/nix"; }

SWITCH_LOG="$STATE_DIR/$VM-last-switch.log"

cmd_switch() {
  local host="${1:-lab-mini}"
  cmd_sync
  switch_host "$host"
}

# Switches the tree that is in the VM now (no sync).
switch_host() {
  local host="$1" rc=0
  info "darwin-rebuild switch --flake $(flake_ref)#$host (log: $SWITCH_LOG)"
  if run 'test -x /run/current-system/sw/bin/darwin-rebuild' 2>/dev/null; then
    run "sudo -H /run/current-system/sw/bin/darwin-rebuild switch --flake '$(flake_ref)#$host'" 2>&1 \
      | tee "$SWITCH_LOG" || rc=$?
  else
    # First switch: use the darwin-rebuild that matches the host's channel.
    local attr=darwin-rebuild channel
    channel="$(run "$NIX --extra-experimental-features 'nix-command flakes' eval --raw '$(flake_ref)#lib.hosts.$host.channel'")"
    [[ "$channel" == stable ]] && attr=darwin-rebuild-stable
    run "sudo -H $NIX --extra-experimental-features 'nix-command flakes' run '$(flake_ref)#$attr' -- switch --flake '$(flake_ref)#$host'" 2>&1 \
      | tee "$SWITCH_LOG" || rc=$?
  fi
  return "$rc"
}

# What a fresh Mac mini runs, minus the clone: the synced tree is used as it is (--local,
# path: flake). After `reset` this exercises the whole first-switch path of the bootstrap.
cmd_bootstrap() {
  local host="${1:-lab-mini}"
  cmd_sync
  info "bootstrap-nix.sh --local $host (inside the VM)"
  run "bash ~/$GUEST_REPO/_install/bootstrap-nix.sh --local $(printf '%q' "$host")"
}

cmd_build() {
  local host="${1:-lab-mini}"
  cmd_sync
  run "$NIX --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths '$(flake_ref)#darwinConfigurations.$host.system'"
}

copy_lock_back() {
  local ip
  ip="$(vm_ip)"
  /usr/bin/scp "${SSH_OPTS[@]}" "$GUEST_USER@$ip:$GUEST_REPO/nix/flake.lock" "$REPO/nix/flake.lock"
  info "flake.lock copied back to $REPO/nix/flake.lock"
}

cmd_lock() {
  cmd_sync
  run "cd $GUEST_REPO/nix && $NIX --extra-experimental-features 'nix-command flakes' flake lock"
  copy_lock_back
}

cmd_update() {
  cmd_sync
  run "cd $GUEST_REPO/nix && $NIX --extra-experimental-features 'nix-command flakes' flake update"
  copy_lock_back
}

cmd_check() {
  cmd_sync
  run "$NIX --extra-experimental-features 'nix-command flakes' flake check '$(flake_ref)'"
}

cmd_ssh() {
  boot
  if [[ $# -eq 0 ]]; then
    local ip
    ip="$(vm_ip)"
    exec /usr/bin/ssh "${SSH_OPTS[@]}" -t "$GUEST_USER@$ip"
  fi
  run "$@"
}

# ── Assertions (_test/lab-checks/*.sh are sourced in order) ──────────────
PASS=0 FAIL=0 SKIP=0
check() {
  if run "$2" >/dev/null 2>&1; then echo "  OK    $1"; PASS=$((PASS + 1))
  else echo "  FAIL  $1"; FAIL=$((FAIL + 1)); fi
}
check_not() {
  if run "$2" >/dev/null 2>&1; then echo "  FAIL  $1"; FAIL=$((FAIL + 1))
  else echo "  OK    $1"; PASS=$((PASS + 1)); fi
}
# Runs in a login shell of the host user (PATH from nix-darwin's /etc/bashrc, like T3/ssh callers).
check_user() { check "$1" "sh -lc $(printf '%q' "$2")"; }
skip() { echo "  SKIP  $1 ($2)"; SKIP=$((SKIP + 1)); }

cmd_verify() {
  HOST="${1:-lab-mini}"
  HOST_USER="${LAB_USER:-$GUEST_USER}"
  # Role from the registry, so check files can skip what does not apply (server/workstation).
  ROLE="$(python3 -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb"))[sys.argv[2]]["role"])' \
    "$REPO/nix/hosts/hosts.toml" "$HOST")" || die "$HOST is not in nix/hosts/hosts.toml"
  # Transcript of the last `switch` (checks may assert on activation output).
  LAB_SWITCH_LOG="${LAB_SWITCH_LOG:-$SWITCH_LOG}"
  export HOST HOST_USER ROLE LAB_SWITCH_LOG
  boot
  wait_ssh
  local f
  for f in "$REPO"/_test/lab-checks/*.sh; do
    echo "── $(basename "$f")"
    # shellcheck source=/dev/null
    source "$f"
  done
  echo "==> $PASS passed, $FAIL failed, $SKIP skipped"
  [[ $FAIL -eq 0 ]]
}

# ── Stow → Home Manager rehearsal ────────────────────────────────────────
# The packages pikachu has stowed (`just link` minus obsidian, never linked there; tmux is gone).
REHEARSAL_PACKAGES=(zsh git nvim lazygit k9s tuicr hunk worktrunk herdr claude ghostty zed cursor)

# Lays out the guest's home like pikachu's, then stows (args: fold 0|1, stow binary, packages).
# The apps had created these directories before Stow ran on pikachu (Claude Code its ~/.claude),
# so Stow linked the files inside. fold=1: btop had not run, so Stow links ~/.config/btop whole.
REHEARSAL_STOW='
set -euo pipefail
fold="$1" stow="$2"
shift 2
cd "$HOME"
for dir in .config .local/bin .config/btop/themes .config/k9s/skins .config/lazygit .config/zim \
  .config/herdr/plugins/config/cloudmanic.herdr-plus/projects \
  .config/herdr/plugins/config/cloudmanic.herdr-plus/quick-actions \
  .config/herdr/plugins/config/jhochenbaum.hunkdiff .config/herdr/plugins/config/persiyanov.reviewr \
  .config/herdr/plugins/config/sessionizer .config/herdr/plugins/config/worktrunk \
  .config/herdr/plugins/config/clauth .config/zed .cursor "Library/Application Support/Cursor/User" .claude; do
  if [ "$fold" = 1 ]; then case "$dir" in .config/btop*) continue ;; esac; fi
  mkdir -p "$dir"
done
# The image ships some of these as files; Stow refuses to replace them.
for f in .zshrc .zshenv .zprofile .gitconfig; do
  if [ -e "$f" ] && [ ! -L "$f" ]; then mv "$f" "$f.lab-image"; fi
done
# herdr-lazy rotates its lock next to the resolved file, inside the checkout; Stow links those too.
cp .dotfiles/herdr/.config/herdr/plugins.lock .dotfiles/herdr/.config/herdr/plugins.lock.1
"$stow" -d "$HOME/.dotfiles" -t "$HOME" "$@"
# zed ignores its README now; an older Stow run linked it on pikachu (stow -D skips it).
ln -s .dotfiles/zed/README.md README.md
echo "stowed: $*"
'

# Sets manageLinks = true in the synced host file (a copy stays in <file>.rehearsal) — a switch of
# it must stop at the dotfile guard. Args: host.
REHEARSAL_OPT_IN='
set -euo pipefail
f="$HOME/.dotfiles/nix/hosts/$1.nix"
cp "$f" "$f.rehearsal"
if grep -Eq "^[^#]*my\.dotfiles\.manageLinks[[:space:]]*=" "$f"; then
  sed -E -i "" "s/(my\.dotfiles\.manageLinks[[:space:]]*=[[:space:]]*)(true|false)/\1true/" "$f"
else
  awk "{ line[NR] = \$0 } \$0 == \"}\" { last = NR }
    END { for (i = 1; i <= NR; i++) { if (i == last) print \"  home-manager.sharedModules = [ { my.dotfiles.manageLinks = true; } ];\"; print line[i] } }" \
    "$f.rehearsal" >"$f"
fi
grep -n "manageLinks" "$f"
'

# Home Manager's links below $HOME, the paths only (their targets name the generation), sorted.
REHEARSAL_HM_INVENTORY='cd "$HOME" && { find . \( -path ./Library -o -path ./.dotfiles -o -path ./.Trash -o -path ./.cache -o -path ./.local/state \) -prune -o -type l -print; find "./Library/Application Support/Cursor" -type l -print; } 2>/dev/null |
  while IFS= read -r l; do case "$(readlink "$l")" in /nix/store/*-home-manager-files/*) printf "%s\n" "${l#./}" ;; esac; done | LC_ALL=C sort'

# --fail-switch: an /etc/zshrc of unknown content makes nix-darwin abort its activation ("Unexpected
# files in /etc") after the dotfile guard, before Home Manager. The symlink waits beside it.
ETC_BROKEN=0
break_switch() {
  run 'test -L /etc/zshrc' || die "--fail-switch: /etc/zshrc is not nix-darwin's link — switch the VM once first"
  run 'set -e; sudo mv /etc/zshrc /etc/zshrc.rehearsal
    { cat /etc/zshrc.rehearsal; echo "# stow-rehearsal: unknown content"; } | sudo tee /etc/zshrc >/dev/null'
  ETC_BROKEN=1
}
mend_switch() {
  [[ "$ETC_BROKEN" -eq 1 ]] || return 0
  run 'sudo mv -f /etc/zshrc.rehearsal /etc/zshrc' && ETC_BROKEN=0
}

# --kill-switch, in the guest (args: host, stow): starts the cutover, SIGKILLs the script once its
# darwin-rebuild switch runs, and checks that the switch holds the run's lock (a flock on run.lock)
# until its activation has exited — a rollback --dry-run is refused meanwhile — and that the
# journal waits at phase switch for the next run.
REHEARSAL_KILL_SWITCH='
set -uo pipefail
host="$1" stow="$2" state="$HOME/.local/state/stow-to-hm" script="$HOME/.dotfiles/_install/stow-to-hm.sh"
lock_free() { perl -MFcntl=:flock -e "exit 0 unless open(my \$h, q(<), shift); exit(flock(\$h, LOCK_EX | LOCK_NB) ? 0 : 1)" "$state/run.lock"; }
STOW="$stow" nohup bash "$script" --host "$host" --yes >"$HOME/stow-to-hm-killed.log" 2>&1 </dev/null &
pid=$!
for _ in $(seq 1 1200); do
  pgrep -f "darwin-rebuild switch" >/dev/null && break
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.5
done
pgrep -f "darwin-rebuild switch" >/dev/null || { echo "the cutover never reached its switch:"; cat "$HOME/stow-to-hm-killed.log"; exit 1; }
kill -KILL "$pid"
wait "$pid" 2>/dev/null
kill -0 "$pid" 2>/dev/null && { echo "the cutover (pid $pid) survived SIGKILL"; exit 1; }
echo "killed the cutover script (pid $pid) during its switch; the lock is held by: $(lsof -t "$state/run.lock" 2>/dev/null | tr "\n" " ")"
if STOW="$stow" bash "$script" --host "$host" --rollback --dry-run >"$HOME/stow-to-hm-probe.log" 2>&1; then
  echo "a rollback --dry-run got in while the killed run'"'"'s switch was running:"; cat "$HOME/stow-to-hm-probe.log"; exit 1
fi
grep -q "another stow-to-hm run" "$HOME/stow-to-hm-probe.log" || { echo "the probe failed, but not at the lock:"; cat "$HOME/stow-to-hm-probe.log"; exit 1; }
pgrep -f "darwin-rebuild switch" >/dev/null && echo "a rollback was refused while that switch still ran"
for _ in $(seq 1 1200); do lock_free && break; sleep 0.5; done
lock_free || { echo "the lock is still held ten minutes later"; exit 1; }
pgrep -f "darwin-rebuild switch" >/dev/null && { echo "the lock went while darwin-rebuild still runs"; exit 1; }
grep -qx "phase=switch" "$state/$host.journal" || { echo "the killed cutover left no journal at phase switch"; exit 1; }
if bash "$script" --verify --host "$host" >/dev/null 2>&1; then echo "--verify passed over the killed run'"'"'s journal"; exit 1; fi
echo "the lock went with the activation; the journal waits at phase switch"
'

# Links into the checkout below $HOME, "path -> target", sorted (Home Manager's point into the store).
REHEARSAL_INVENTORY='cd "$HOME" && { find . \( -path ./Library -o -path ./.dotfiles -o -path ./.Trash -o -path ./.cache -o -path ./.local/state \) -prune -o -type l -print; find "./Library/Application Support/Cursor" -type l -print; } 2>/dev/null |
  while IFS= read -r l; do t=$(readlink "$l"); case "$t" in /nix/store/*) ;; *.dotfiles/*) printf "%s -> %s\n" "${l#./}" "$t" ;; esac; done | LC_ALL=C sort'

host_role() {
  python3 -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb"))[sys.argv[2]]["role"])' \
    "$REPO/nix/hosts/hosts.toml" "$1" 2>/dev/null || die "$1 is not in nix/hosts/hosts.toml"
}

# What the cutover on pikachu does, in the order it happens there: Stow links first, a switch
# that must leave them alone (manageLinks = false), then _install/stow-to-hm.sh, which switches.
# No sync after the cutover — it would revert the host file the script changed in the VM.
cmd_stow_rehearsal() {
  local host=lab-workstation rollback=0 fold=0 failswitch=0 failtakeover=0 killswitch=0 failrerun=0
  local arg stow before after hm_links cutover verify rc=0
  for arg in "$@"; do
    case "$arg" in
      --rollback) rollback=1 ;;
      --fold) fold=1 ;;
      --fail-switch) failswitch=1 ;;
      --fail-takeover) failtakeover=1 ;;
      --kill-switch) killswitch=1 ;;
      --fail-rerun) failrerun=1 ;;
      -*) die "unknown option $arg" ;;
      *) host="$arg" ;;
    esac
  done
  [[ "$(host_role "$host")" == workstation ]] || die "$host is not a workstation"
  cmd_sync
  if run 'test -L "$HOME/.zshrc" && case "$(readlink "$HOME/.zshrc")" in /nix/store/*) true ;; *) false ;; esac'; then
    die "the VM is past a cutover (Home Manager links ~/.zshrc) — reset it first: NIX_LAB_VM=$VM $0 reset"
  fi
  trap 'mend_switch || echo "WARNING: put /etc/zshrc back by hand: $0 ssh sudo mv -f /etc/zshrc.rehearsal /etc/zshrc" >&2' EXIT
  info "GNU Stow from the flake's nixpkgs (GC root ~/.cache/stow-rehearsal)"
  stow="$(run "$NIX --extra-experimental-features 'nix-command flakes' build --print-out-paths \
    --out-link \"\$HOME/.cache/stow-rehearsal\" --inputs-from '$(flake_ref)' nixpkgs#stow")/bin/stow"
  info "Stowing like pikachu: ${REHEARSAL_PACKAGES[*]}$([[ "$fold" -eq 0 ]] || echo ' (~/.config/btop folded)')"
  run "bash -s -- $(printf '%q ' "$fold" "$stow" "${REHEARSAL_PACKAGES[@]}")" <<<"$REHEARSAL_STOW"
  if [[ "$fold" -eq 1 ]]; then
    run 'test "$(readlink "$HOME/.config/btop")" = ../.dotfiles/zsh/.config/btop' ||
      die "--fold: Stow did not fold ~/.config/btop"
  fi
  info "Switch over the Stow home (manageLinks = false)"
  switch_host "$host" || die "the switch over the Stow home failed (log: $SWITCH_LOG)"
  verify="bash ~/$GUEST_REPO/_install/stow-to-hm.sh --verify --host $host"
  run "$verify"
  before="$(run "$REHEARSAL_INVENTORY")"
  info "$(printf '%s\n' "$before" | grep -c .) Stow links before the cutover"

  # The guard (nix/modules/darwin/workstation/dotfiles-guard.nix) opens the activation: a switch
  # that would meet these Stow links stops before nix-homebrew, Homebrew or Home Manager run.
  info "Rejected activation: manageLinks = true over the Stow links must change nothing"
  run "bash -s -- $(printf '%q' "$host")" <<<"$REHEARSAL_OPT_IN"
  switch_host "$host" || rc=$?
  run "mv ~/$GUEST_REPO/nix/hosts/$host.nix.rehearsal ~/$GUEST_REPO/nix/hosts/$host.nix"
  [[ "$rc" -ne 0 ]] || die "a manageLinks = true switch over the Stow links succeeded — the guard did not stop it"
  grep -q 'Home Manager would link through these GNU Stow links' "$SWITCH_LOG" ||
    die "the switch failed, but not at the dotfile guard (log: $SWITCH_LOG)"
  if grep -Eq 'setting up Homebrew prefixes|Homebrew bundle|Activating home-manager' "$SWITCH_LOG"; then
    die "the switch got past the guard before it stopped (log: $SWITCH_LOG)"
  fi
  after="$(run "$REHEARSAL_INVENTORY")"
  [[ "$before" == "$after" ]] || {
    diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") || true
    die "the rejected activation changed the Stow links (diff above)"
  }
  info "The rejected activation stopped at the guard and left every Stow link alone"

  # The script switches itself (sudo darwin-rebuild switch of ~/.dotfiles/nix) and verifies.
  cutover="STOW=$(printf '%q' "$stow") bash ~/$GUEST_REPO/_install/stow-to-hm.sh --host $host --yes"
  if [[ "$failtakeover" -eq 1 ]]; then
    # The rollback builds the system that is active anyway: only its own switch's exit 0 counts.
    info "A cutover killed after stow -D, then its rollback through a broken switch: it must stay pending"
    rc=0
    run "STOW_TO_HM_TEST_SIGNAL=KILL STOW_TO_HM_TEST_SIGNAL_AT=unstow $cutover" 2>&1 | tee "$SWITCH_LOG" || rc=$?
    [[ "$rc" -ne 0 ]] || die "--fail-takeover: the cutover was not killed (log: $SWITCH_LOG)"
    run "test -f ~/.local/state/stow-to-hm/$host.journal" || die "--fail-takeover: the killed cutover left no journal"
    break_switch
    rc=0
    run "$cutover --rollback" 2>&1 | tee "$SWITCH_LOG" || rc=$?
    mend_switch
    [[ "$rc" -ne 0 ]] || die "--fail-takeover: the rollback succeeded although its switch was broken (log: $SWITCH_LOG)"
    grep -q 'but its switch is pending' "$SWITCH_LOG" ||
      die "--fail-takeover: the rollback did not keep its switch pending (log: $SWITCH_LOG)"
    if run "$verify" >/dev/null 2>&1; then die "--fail-takeover: --verify passed while the switch is pending"; fi
    run "$cutover --rollback" 2>&1 | tee "$SWITCH_LOG" || die "--fail-takeover: the retry failed (log: $SWITCH_LOG)"
    grep -q 'switched and verified' "$SWITCH_LOG" || die "--fail-takeover: the retry did not switch (log: $SWITCH_LOG)"
    run "$verify"
    after="$(run "$REHEARSAL_INVENTORY")"
    [[ "$before" == "$after" ]] || {
      diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") || true
      die "--fail-takeover: the Stow links are not exactly as before (diff above)"
    }
    info "The rollback of the killed cutover stayed pending until its own switch got through"
  fi
  if [[ "$failswitch" -eq 1 ]]; then
    info "Cutover with a switch that fails before Home Manager (unknown /etc/zshrc): it must undo"
    break_switch
    rc=0
    run "$cutover" 2>&1 | tee "$SWITCH_LOG" || rc=$?
    mend_switch
    [[ "$rc" -ne 0 ]] || die "--fail-switch: the cutover succeeded although its switch was broken (log: $SWITCH_LOG)"
    grep -q 'Unexpected files in /etc' "$SWITCH_LOG" || die "--fail-switch: the switch failed, but not at /etc (log: $SWITCH_LOG)"
    grep -q 'Back as before: Stow links the dotfiles' "$SWITCH_LOG" || die "--fail-switch: the cutover did not undo (log: $SWITCH_LOG)"
    run "$verify" || die "--fail-switch: --verify fails after the undo (the journal should be closed)"
    after="$(run "$REHEARSAL_INVENTORY")"
    [[ "$before" == "$after" ]] || {
      diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") || true
      die "--fail-switch: the undo did not restore the Stow links exactly (diff above)"
    }
    info "The failed cutover put every Stow link back and closed its journal; now the retry"
  fi
  if [[ "$killswitch" -eq 1 ]]; then
    info "Cutover killed (SIGKILL) during its switch: the switch keeps the lock until its activation exits"
    run "bash -s -- $(printf '%q ' "$host" "$stow")" <<<"$REHEARSAL_KILL_SWITCH" ||
      die "--kill-switch failed (above; the killed run's output: $0 ssh cat stow-to-hm-killed.log)"
    info "The next cutover run takes the killed run's journal over"
  fi
  info "Cutover: _install/stow-to-hm.sh --host $host --yes (switches; log: $SWITCH_LOG)"
  run "$cutover" 2>&1 | tee "$SWITCH_LOG" || die "the cutover failed (log: $SWITCH_LOG) — see its last lines for what it put back"
  run "$verify"
  if [[ "$fold" -eq 1 ]]; then
    run 'test -d "$HOME/.config/btop" && test ! -L "$HOME/.config/btop"' ||
      die "--fold: Home Manager did not make ~/.config/btop a directory"
    run "grep -q \"\$(printf 'zsh\\t.config/btop\\t../.dotfiles/zsh/.config/btop\\tfold')\" ~/.local/state/stow-to-hm/$host.links" ||
      die "--fold: the record does not mark ~/.config/btop as a fold"
  fi

  # Life after the cutover: a plain switch of the checkout (just nix-switch) keeps every link.
  hm_links="$(run "$REHEARSAL_HM_INVENTORY")"
  info "Plain switch after the cutover ($(printf '%s\n' "$hm_links" | grep -c .) Home Manager links)"
  switch_host "$host" || die "the switch after the cutover failed (log: $SWITCH_LOG)"
  run "$verify"
  [[ "$hm_links" == "$(run "$REHEARSAL_HM_INVENTORY")" ]] || die "the switch after the cutover changed Home Manager's links"

  if [[ "$failrerun" -eq 1 ]]; then
    # The rerun builds the system that is active already: only its own switch's exit 0 counts.
    info "Rerun for a stray Stow link (~/mcp-servers.json) through a broken switch: it must stay pending"
    run "$(printf '%q' "$stow") -d ~/$GUEST_REPO -t ~ claude && test -L ~/mcp-servers.json" ||
      die "--fail-rerun: stow did not link ~/mcp-servers.json again"
    break_switch
    rc=0
    run "$cutover" 2>&1 | tee "$SWITCH_LOG" || rc=$?
    mend_switch
    [[ "$rc" -ne 0 ]] || die "--fail-rerun: the rerun succeeded although its switch was broken (log: $SWITCH_LOG)"
    grep -q 'but its switch is pending' "$SWITCH_LOG" || die "--fail-rerun: the rerun did not keep its switch pending (log: $SWITCH_LOG)"
    if run "$verify" >/dev/null 2>&1; then die "--fail-rerun: --verify passed while the rerun's switch is pending"; fi
    run "$cutover" 2>&1 | tee "$SWITCH_LOG" || die "--fail-rerun: the retry failed (log: $SWITCH_LOG)"
    grep -q 'switched and verified' "$SWITCH_LOG" || die "--fail-rerun: the retry did not switch (log: $SWITCH_LOG)"
    run "$verify"
    run 'test ! -L ~/mcp-servers.json' || die "--fail-rerun: the stray link is still there"
    info "The rerun stayed pending until its own switch got through; the stray link is gone"
  fi

  if [[ "$rollback" -eq 1 ]]; then
    if [[ "$failswitch" -eq 1 ]]; then
      info "Rollback with a switch that fails before Home Manager: the Stow links stay, the switch pending"
      break_switch
      rc=0
      run "$cutover --rollback" 2>&1 | tee "$SWITCH_LOG" || rc=$?
      mend_switch
      [[ "$rc" -ne 0 ]] || die "--fail-switch: the rollback succeeded although its switch was broken (log: $SWITCH_LOG)"
      grep -q 'but its switch is pending' "$SWITCH_LOG" ||
        die "--fail-switch: the rollback did not keep its switch pending (log: $SWITCH_LOG)"
      if run "$verify" 2>&1 | tee -a "$SWITCH_LOG"; then
        die "--fail-switch: --verify passed while the rollback's switch is pending"
      fi
      grep -q 'the switch is pending' "$SWITCH_LOG" || die "--fail-switch: --verify does not name the pending switch"
      run "test -f ~/.local/state/stow-to-hm/$host.journal" || die "--fail-switch: the journal is gone"
      info "The rollback kept its journal (switch pending); now the retry, which must switch"
    fi
    info "Rollback: _install/stow-to-hm.sh --rollback --host $host --yes (switches)"
    run "$cutover --rollback" 2>&1 | tee "$SWITCH_LOG" || die "the rollback failed (log: $SWITCH_LOG)"
    grep -q 'switched and verified' "$SWITCH_LOG" || die "the rollback did not switch (log: $SWITCH_LOG)"
    run "$verify"
    after="$(run "$REHEARSAL_INVENTORY")"
    if [[ "$before" != "$after" ]]; then
      diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") || true
      die "the rollback did not restore the Stow links exactly (diff above: < before, > after)"
    fi
    info "The rollback restored all Stow links exactly$([[ "$fold" -eq 0 ]] || echo ', the ~/.config/btop fold included')"
  fi
  info "Rehearsal done. Next: NIX_LAB_VM=$VM $0 verify $host"
}

cmd_status() {
  tart list | grep -E "^(Source|local).*($VM|Name)" || true
  vm_running "$VM" && echo "IP: $(tart ip "$VM" 2>/dev/null || echo '?')"
}

case "${1:-}" in
  up) shift; cmd_up "$@" ;;
  snapshot) shift; cmd_snapshot ;;
  reset) shift; cmd_reset ;;
  rebrew) shift; cmd_rebrew ;;
  sync) shift; cmd_sync ;;
  ssh) shift; cmd_ssh "$@" ;;
  switch) shift; cmd_switch "$@" ;;
  bootstrap) shift; cmd_bootstrap "$@" ;;
  build) shift; cmd_build "$@" ;;
  lock) shift; cmd_lock ;;
  update) shift; cmd_update ;;
  check) shift; cmd_check ;;
  verify) shift; cmd_verify "$@" ;;
  stow-rehearsal) shift; cmd_stow_rehearsal "$@" ;;
  status) cmd_status ;;
  stop) tart stop "$VM" ;;
  destroy) tart stop "$VM" 2>/dev/null || true; tart delete "$VM" ;;
  *) sed -n '2,38p' "$0"; exit 1 ;;
esac
