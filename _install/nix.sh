#!/usr/bin/env bash
# Install Nix via the Determinate Systems installer.
# Re-runnable: the installer detects existing installations and prompts.

set -euo pipefail

echo "==> Installing Nix (Determinate Systems)..."

if command -v nix >/dev/null 2>&1; then
    echo "    Nix is already installed: $(nix --version)"
    echo "    To re-install, run: /nix/nix-installer uninstall  (then re-run this script)"
    exit 0
fi

curl --proto '=https' --tlsv1.2 -sSf -L \
    https://install.determinate.systems/nix \
    | sh -s -- install --determinate

echo ""
echo "==> Nix installed. Open a new shell, then:"
echo "    nix --version"
echo "    nix flake show ~/.dotfiles/nix"
