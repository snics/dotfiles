#!/usr/bin/env bash
# Install Nix with the official installer (NixOS/nix-installer).
#
# The installer only bootstraps: on the first `darwin-rebuild switch`, nix-darwin takes
# over nix.conf and the nix-daemon and moves the installer's files to *.before-nix-darwin.
# The Nix store volume is encrypted automatically when FileVault is on (unencrypted on
# the Mac minis, which run with FileVault off + auto-login).
#
# Re-runnable. NIX_INSTALL_NO_CONFIRM=1 skips the installer's confirmation (bootstrap).
set -euo pipefail

NIX=/nix/var/nix/profiles/default/bin/nix

echo "==> Installing Nix (official NixOS installer)..."

if [[ -x "$NIX" ]] || command -v nix >/dev/null 2>&1; then
    echo "    Nix is already installed: $("$NIX" --version 2>/dev/null || nix --version)"
    echo "    To re-install, run: /nix/nix-installer uninstall  (then re-run this script)"
    exit 0
fi

args=(install --enable-flakes)
[[ -n "${NIX_INSTALL_NO_CONFIRM:-}" ]] && args+=(--no-confirm)

curl --proto '=https' --tlsv1.2 -sSfL https://channels.nixos.org/nix-latest/nix-installer \
    | sh -s -- "${args[@]}"

echo ""
echo "==> Nix installed. Open a new shell, then:"
echo "    nix --version"
echo "    nix flake show ~/.dotfiles/nix"
