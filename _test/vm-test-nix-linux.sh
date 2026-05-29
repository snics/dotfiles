#!/usr/bin/env bash
# shellcheck disable=SC2016
# Nix flake eval test in a Linux VM (headless, Lima).
#
# Boots a Lima Ubuntu VM, installs Lix, and runs evaluation-only checks
# against the nix-darwin flake to validate the module tree compiles on a
# non-Darwin host. Cannot run `darwin-rebuild` (Darwin-only) — that's
# what vm-test-nix-foundation.sh does. This catches: module-system
# errors, option type mismatches, mkIf collisions, broken imports.
#
# Requires: lima.
set -euo pipefail

if ! command -v limactl &>/dev/null; then
  echo "ERROR: lima not found. Install with: brew install lima"
  exit 1
fi

VM_NAME="nix-linux-$(date +%s)"
DOTFILES="${DOTFILES_HOST_PATH:-$HOME/.dotfiles}"

cleanup() {
  echo "==> Cleaning up..."
  limactl stop "$VM_NAME" 2>/dev/null || true
  limactl delete -f "$VM_NAME" 2>/dev/null || true
}
trap cleanup EXIT

echo "==> Creating Lima VM..."
limactl create --name="$VM_NAME" --cpus=2 --memory=4 --disk=20 --vm-type=vz \
  template://ubuntu --tty=false

echo "==> Starting VM..."
limactl start "$VM_NAME"

lima_run() {
  limactl shell "$VM_NAME" -- bash -c "$1"
}

echo "==> Installing prerequisites (curl, xz, ca-certificates)..."
lima_run '
  sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl xz-utils ca-certificates
'

echo "==> Installing Lix (multi-user)..."
lima_run 'curl --proto "=https" --tlsv1.2 -sSf -L https://install.lix.systems/lix \
    | sh -s -- install --no-confirm'

# Grant the lima user trusted-user rights so client-side --system overrides
# are honored. Otherwise cross-platform aarch64-darwin eval silently falls
# back to aarch64-linux.
echo "==> Granting lima user trusted-users in nix.conf..."
lima_run 'echo "trusted-users = root lima" | sudo tee -a /etc/nix/nix.conf >/dev/null \
  && sudo systemctl restart nix-daemon.service'

# Copy flake to a path without spaces (Lima mounts the host home as-is)
echo "==> Copying flake into VM..."
lima_run "rm -rf /tmp/flake && cp -r '$DOTFILES/nix' /tmp/flake"

# Source Lix profile in every subsequent command — non-login shells don't
# pick up /etc/profile automatically when invoked via `limactl shell -- bash -c`.
NIX_ENV='. /etc/profile.d/nix.sh 2>/dev/null || . ~/.nix-profile/etc/profile.d/nix.sh'

echo ""
echo "==> Running Nix evaluation checks..."

ERRORS=0
check() {
  local desc="$1"
  shift
  local out
  if out=$(lima_run "$NIX_ENV; $*" 2>&1); then
    echo "    OK: $desc"
  else
    echo "    FAIL: $desc"
    echo "$out" | sed 's/^/      | /' | head -120
    ERRORS=$((ERRORS + 1))
  fi
}

# 1. Nix itself works
check "nix --version" 'nix --version'

# 2. Flake metadata parses cleanly
check "nix flake metadata /tmp/flake" \
  'nix --extra-experimental-features "nix-command flakes" flake metadata /tmp/flake'

# 3. Eval pikachu darwinConfiguration cross-platform.
#    --system aarch64-darwin forces nix to evaluate the Darwin code path
#    even on a Linux host (otherwise home-manager auto-routes through its
#    nixos/common module and fails on platform-defaulted options).
check "eval darwinConfigurations.pikachu.system" \
  'nix --extra-experimental-features "nix-command flakes" eval --impure \
     --system aarch64-darwin --show-trace --raw \
     "/tmp/flake#darwinConfigurations.pikachu.system.outPath"'

# 4. Same for vm-test
check "eval darwinConfigurations.vm-test.system" \
  'nix --extra-experimental-features "nix-command flakes" eval --impure \
     --system aarch64-darwin --show-trace --raw \
     "/tmp/flake#darwinConfigurations.vm-test.system.outPath"'

# 5. Flake check (eval-only, no builds)
check "nix flake check --no-build --all-systems" \
  'nix --extra-experimental-features "nix-command flakes" flake check --no-build --all-systems /tmp/flake'

echo ""
if [[ $ERRORS -gt 0 ]]; then
  echo "==> $ERRORS Linux Nix eval check(s) FAILED"
  exit "$ERRORS"
fi
echo "==> All Linux Nix eval checks passed ✓"
