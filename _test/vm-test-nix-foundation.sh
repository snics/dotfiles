#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2029
# Nix-Darwin Foundation VM test (headless, macOS).
#
# Spins up a Tart macOS VM (tahoe-base), installs Lix (Nix fork), applies
# the `vm-test` darwinConfiguration, validates Touch ID PAM file + Dark Mode,
# and proves Foundation did NOT touch Homebrew.
#
# Auth: SSH key injected via `tart exec` (guest agent) — same pattern as
# vm-test-macos.sh.
#
# Why Lix and not Determinate: Determinate's installer hard-codes
# `encrypt = true` for the APFS Nix Store volume. Tart guests have no
# Secure Enclave, so diskutil refuses with `-69596`. Lix's installer
# creates an unencrypted APFS volume and completes cleanly in Tart.
# Verified 2026-05-28 with Lix nix-installer v3.95.0 → nix 2.95.2.
#
# Requires: tart, ssh-keygen. NO sshpass.
set -euo pipefail

if ! command -v tart &>/dev/null; then
  echo "ERROR: tart not found. Install with: brew install cirruslabs/cli/tart"
  exit 1
fi

VM_NAME="nix-foundation-$(date +%s)"
IMAGE="${TART_IMAGE:-ghcr.io/cirruslabs/macos-tahoe-base:latest}"
DOTFILES="${DOTFILES_HOST_PATH:-$HOME/.dotfiles}"
SSH_KEY="/tmp/tart-nix-foundation-key-$$"

INTERACTIVE=false
for arg in "$@"; do
  case $arg in
    -i|--interactive) INTERACTIVE=true ;;
  esac
done

cleanup() {
  echo "==> Cleaning up..."
  tart stop "$VM_NAME" 2>/dev/null || true
  tart delete "$VM_NAME" 2>/dev/null || true
  rm -f "$SSH_KEY" "${SSH_KEY}.pub"
}
trap cleanup EXIT

echo "==> Pre-flight checks..."
[[ "$(uname -m)" == "arm64" ]] || { echo "ERROR: Tart requires Apple Silicon"; exit 1; }

echo "==> Cloning macOS VM ($IMAGE)..."
tart clone "$IMAGE" "$VM_NAME"

echo "==> Starting VM with dotfiles share (read-only)..."
if $INTERACTIVE; then
  echo "    (GUI mode — watch the VM window for macOS Security prompts)"
  tart run --dir=dotfiles:"$DOTFILES":ro "$VM_NAME" &
else
  tart run --no-graphics --dir=dotfiles:"$DOTFILES":ro "$VM_NAME" &
fi

echo "==> Waiting for VM IP..."
IP=""
for _ in $(seq 1 60); do
  IP="$(tart ip "$VM_NAME" 2>/dev/null || true)"
  [[ -n "$IP" ]] && break
  sleep 2
done
[[ -n "$IP" ]] || { echo "ERROR: VM did not get IP after 120s"; exit 1; }
echo "    VM IP: $IP"

echo "==> Setting up SSH key authentication..."
ssh-keygen -t ed25519 -f "$SSH_KEY" -N "" -q

echo "    Waiting for guest agent..."
for _ in $(seq 1 60); do
  tart exec "$VM_NAME" true 2>/dev/null && break
  sleep 3
done
tart exec "$VM_NAME" true 2>/dev/null \
  || { echo "ERROR: guest agent unreachable after 180s"; exit 1; }

tart exec -i "$VM_NAME" sh -c \
  'mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys' \
  < "${SSH_KEY}.pub"

SSH_OPTS=(
  -i "$SSH_KEY"
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o ConnectTimeout=10
  -o ServerAliveInterval=30
  -o ServerAliveCountMax=10
)

ssh_run() {
  /usr/bin/ssh "${SSH_OPTS[@]}" "admin@$IP" "$1"
}

echo "==> Waiting for SSH..."
SSH_READY=false
for _ in $(seq 1 60); do
  if ssh_run true 2>/dev/null; then
    SSH_READY=true
    break
  fi
  sleep 3
done
$SSH_READY || { echo "ERROR: SSH not available after 180s"; exit 1; }

# Pre-configure NOPASSWD sudo. The base image grants admin passwordless sudo
# in spirit, but `sudo -v` still prompts; explicit sudoers.d entry fixes it
# and is required for the Determinate installer's sudo escalation.
echo "==> Configuring passwordless sudo..."
ssh_run 'echo "admin" | sudo -S sh -c "echo \"admin ALL=(ALL) NOPASSWD: ALL\" > /etc/sudoers.d/admin-nopasswd"' \
  || { echo "ERROR: failed to configure passwordless sudo"; exit 1; }

echo "==> Installing Lix in VM (unencrypted APFS volume — Tart-compatible)..."
ssh_run 'curl --proto "=https" --tlsv1.2 -sSf -L https://install.lix.systems/lix \
    | sh -s -- install --no-confirm' \
  || { echo "ERROR: Lix install failed"; exit 1; }

echo "==> Copying flake to /tmp/flake (non-spaced, no .git)..."
# Tart shares live under "/Volumes/My Shared Files/<share>/" — spaces break
# nix flake-ref parsing, and a git worktree's `.git` file points to a
# host-only path libgit2 cannot resolve inside the VM. Both sidestepped by
# copying just the flake to /tmp/flake.
ssh_run 'rm -rf /tmp/flake && cp -r "/Volumes/My Shared Files/dotfiles/nix" /tmp/flake' \
  || { echo "ERROR: failed to copy flake into VM"; exit 1; }

echo "==> Running first darwin-rebuild switch..."
# nix-darwin v25.05+ requires sudo for `switch` (system activation runs as root).
# Full nix path because sudo resets PATH.
ssh_run '. /etc/zshrc; \
    sudo /nix/var/nix/profiles/default/bin/nix run \
        github:nix-darwin/nix-darwin/master#darwin-rebuild -- \
        switch --flake /tmp/flake#vm-test' \
  || { echo "ERROR: darwin-rebuild switch failed"; exit 1; }

echo ""
echo "==> Validating Foundation..."

ERRORS=0
check() {
  local desc="$1"
  if ssh_run "$2" >/dev/null 2>&1; then
    echo "    OK: $desc"
  else
    echo "    FAIL: $desc"
    ERRORS=$((ERRORS + 1))
  fi
}
check_inverted() {
  local desc="$1"
  if ssh_run "$2" >/dev/null 2>&1; then
    echo "    FAIL: $desc"
    ERRORS=$((ERRORS + 1))
  else
    echo "    OK: $desc"
  fi
}

check "Touch ID sudo_local file present" \
  'test -f /etc/pam.d/sudo_local && grep -q pam_tid /etc/pam.d/sudo_local'

check "Dark Mode active" \
  'defaults read -g AppleInterfaceStyle 2>/dev/null | grep -q Dark'

check_inverted "Foundation did NOT install Homebrew" \
  'command -v brew >/dev/null 2>&1'

check "nix-darwin generation listed" \
  '. /etc/zshrc; darwin-rebuild --list-generations | tail -1'

check "nix fmt runs" \
  '. /etc/zshrc; /nix/var/nix/profiles/default/bin/nix run /tmp/flake#formatter.aarch64-darwin -- /tmp/flake/flake.nix'

echo ""
if [[ $ERRORS -gt 0 ]]; then
  echo "==> $ERRORS Foundation validation(s) FAILED"
  exit "$ERRORS"
fi
echo "==> All Foundation validations passed ✓"
