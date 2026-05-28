#!/usr/bin/env bash
# Nix-Darwin Foundation VM test (headless).
#
# Spins up a Tart macOS VM, installs Determinate Nix, applies the
# `vm-test` darwinConfiguration, validates Touch ID PAM file + Dark Mode.
#
# Does NOT install Homebrew — Foundation doesn't depend on it.

set -euo pipefail

VM_NAME="nix-foundation-test"
TART_IMAGE="${TART_IMAGE:-ghcr.io/cirruslabs/macos-sequoia-base:latest}"
SSH_USER="${SSH_USER:-admin}"
SSH_PASS="${SSH_PASS:-admin}"
DOTFILES_HOST_PATH="${DOTFILES_HOST_PATH:-$HOME/.dotfiles}"

ssh_opts=(
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o LogLevel=ERROR
)

cleanup() {
    echo "==> Cleaning up VM..."
    tart stop "$VM_NAME" 2>/dev/null || true
    tart delete "$VM_NAME" 2>/dev/null || true
}
trap cleanup EXIT

echo "==> Pre-flight checks..."
command -v tart >/dev/null || { echo "tart not installed (brew install cirruslabs/cli/tart)"; exit 1; }
command -v sshpass >/dev/null || { echo "sshpass not installed (brew install sshpass)"; exit 1; }
[[ "$(uname -m)" == "arm64" ]] || { echo "Tart requires Apple Silicon"; exit 1; }

echo "==> Cloning Tart image (this may take a few minutes on first run)..."
tart clone "$TART_IMAGE" "$VM_NAME"

echo "==> Booting VM..."
tart run --no-graphics --dir="dotfiles:${DOTFILES_HOST_PATH}" "$VM_NAME" &
# shellcheck disable=SC2034  # captured for potential future use
TART_PID=$!

echo "==> Waiting for VM SSH..."
VM_IP=""
for _ in $(seq 1 60); do
    VM_IP="$(tart ip "$VM_NAME" 2>/dev/null || true)"
    [[ -n "$VM_IP" ]] && break
    sleep 2
done
[[ -n "$VM_IP" ]] || { echo "VM never reported an IP"; exit 1; }
echo "    VM IP: $VM_IP"

# Wait for SSH to actually answer
for _ in $(seq 1 30); do
    sshpass -p "$SSH_PASS" ssh "${ssh_opts[@]}" "$SSH_USER@$VM_IP" true 2>/dev/null && break
    sleep 3
done

ssh_run() {
    sshpass -p "$SSH_PASS" ssh "${ssh_opts[@]}" "$SSH_USER@$VM_IP" "$@"
}

echo "==> Installing Determinate Nix in VM..."
ssh_run 'curl --proto "=https" --tlsv1.2 -sSf -L https://install.determinate.systems/nix \
    | sh -s -- install --determinate --no-confirm'

echo "==> Running first darwin-rebuild switch..."
# nix-darwin v25.05+ requires sudo for `switch` (system activation must run as root).
# Full nix path because sudo resets PATH; sequoia-base has NOPASSWD sudo for admin.
# `path:` prefix bypasses git detection — the shared dotfiles dir may be a git
# worktree whose `.git` file points to a host-only path libgit2 cannot resolve
# inside the VM. Lock-less evaluation is fine for the VM test (regenerable).
ssh_run '. /etc/zshrc; \
    sudo /nix/var/nix/profiles/default/bin/nix run \
        github:nix-darwin/nix-darwin/master#darwin-rebuild -- \
        switch --flake "path:/Volumes/My Shared Files/dotfiles/nix#vm-test"'

echo "==> Validating Foundation..."

# 1. Touch ID PAM file exists (headless-safe check)
# shellcheck disable=SC2015
ssh_run 'test -f /etc/pam.d/sudo_local && grep -q pam_tid /etc/pam.d/sudo_local' \
    && echo "    OK: Touch ID sudo_local file present" \
    || { echo "    FAIL: Touch ID sudo_local file missing or wrong"; exit 1; }

# 2. Dark Mode is set
# shellcheck disable=SC2015
ssh_run 'defaults read -g AppleInterfaceStyle 2>/dev/null' \
    | grep -q Dark \
    && echo "    OK: Dark Mode active" \
    || { echo "    FAIL: AppleInterfaceStyle is not Dark"; exit 1; }

# 3. Homebrew not installed (we promised not to touch it)
# shellcheck disable=SC2015
ssh_run 'command -v brew >/dev/null 2>&1' \
    && { echo "    FAIL: brew exists in VM — Foundation touched Homebrew"; exit 1; } \
    || echo "    OK: brew not installed (Foundation did NOT touch Homebrew)"

# 4. nix-darwin generation exists
# shellcheck disable=SC2015
ssh_run '. /etc/zshrc; darwin-rebuild --list-generations | tail -1' \
    && echo "    OK: nix-darwin generation listed"

# 5. nix fmt works (invoke formatter package directly via path: ref to bypass git)
# shellcheck disable=SC2015
ssh_run '. /etc/zshrc; \
    /nix/var/nix/profiles/default/bin/nix run \
        "path:/Volumes/My Shared Files/dotfiles/nix#formatter.aarch64-darwin" \
        -- "/Volumes/My Shared Files/dotfiles/nix/flake.nix"' \
    && echo "    OK: nix fmt runs"

echo ""
echo "==> All Foundation validations passed ✓"
