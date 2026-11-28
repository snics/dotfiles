#!/usr/bin/env bash
# Dotfiles bootstrap — curl-pipeable first-run script
# Usage: curl -fsSL https://raw.githubusercontent.com/snics/dotfiles/master/bootstrap.sh | bash
#        curl -fsSL …/bootstrap.sh | bash -s -- --host <name>   (a host in nix/hosts/hosts.toml)
#
# What this does:
#   1. Install Xcode Command Line Tools (macOS only, if missing)
#   2. Clone dotfiles to ~/.dotfiles (if missing)
#   3. macOS, registered host (--host, else this Mac's LocalHostName): offer the Nix path —
#      hand off to _install/bootstrap-nix.sh (nix-darwin + Home Manager) and stop here
#   4. Install Homebrew (if missing), then just + stow via Homebrew
#   5. Hand off to: just all
#
# Options: --host <name>   registry host this Mac is (default: its LocalHostName)
#          --nix | --brew  take that path without asking (without a terminal: Homebrew unless --nix)

set -euo pipefail

DOTFILES="$HOME/.dotfiles"
REPO="https://github.com/snics/dotfiles.git"
NAME_RE='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
HOST=""
HOST_GIVEN=0
CHOICE=""

die() { echo "ERROR: $*" >&2; exit 1; }

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --host) [[ $# -ge 2 ]] || die "--host needs a value"; HOST="$2"; HOST_GIVEN=1; shift 2 ;;
            --host=*) HOST="${1#*=}"; HOST_GIVEN=1; shift ;;
            --nix) CHOICE=nix; shift ;;
            --brew) CHOICE=brew; shift ;;
            *) die "unknown argument: $1 (options: --host <name>, --nix, --brew)" ;;
        esac
    done
}

# Whether <host> has a table in nix/hosts/hosts.toml: 0 yes, 1 no, 3 cannot tell. Read as TOML
# ([pikachu], ["pikachu"], ['pikachu'], escapes) by _install/fleet_registry.py — with tomllib, or
# on the Command Line Tools' Python 3.9 of a fresh Mac by its strict subset reader, which says
# "cannot tell" (3) rather than guess. No Python or no helper: cannot tell either; Nix reads the
# registry once bootstrap-nix.sh has installed it.
registered() {
    local py rc helper="$DOTFILES/_install/fleet_registry.py"
    [[ "$1" =~ $NAME_RE ]] || return 1
    [[ -f "$helper" ]] || return 3
    for py in python3 /usr/bin/python3; do
        command -v "$py" >/dev/null 2>&1 || continue
        rc=0
        "$py" "$helper" --root "$DOTFILES" exists "$1" >/dev/null 2>&1 || rc=$?
        case "$rc" in 0 | 1) return "$rc" ;; esac # 3: the next Python may have tomllib
    done
    return 3
}

# The Nix path needs macOS and a host from nix/hosts/hosts.toml; Homebrew + Stow stays the default
# for everything else.
want_nix() {
    local answer
    [[ "$CHOICE" != brew ]] || return 1
    if [[ "$(uname -s)" != Darwin ]]; then
        [[ "$CHOICE" != nix ]] || die "--nix: nix-darwin needs macOS"
        return 1
    fi
    [[ -n "$HOST" ]] || HOST="$(scutil --get LocalHostName 2>/dev/null || true)"
    local reg=0
    registered "$HOST" || reg=$?
    if [[ "$reg" -eq 3 ]]; then
        if [[ "$HOST_GIVEN" -ne 1 && "$CHOICE" != nix ]]; then
            echo "==> Cannot read nix/hosts/hosts.toml before Nix (no Python >= 3.11 here) — Homebrew + Stow (for the Nix path: --host <name>)"
            return 1
        fi
        echo "==> Cannot read nix/hosts/hosts.toml before Nix (no Python >= 3.11 here) — bootstrap-nix.sh checks $HOST once Nix is installed"
        reg=0
    fi
    if [[ "$reg" -ne 0 ]]; then
        if [[ "$HOST_GIVEN" -eq 1 || "$CHOICE" == nix ]]; then
            die "'$HOST' is not in nix/hosts/hosts.toml — register it first (just host-add …, commit, push), or drop --host/--nix"
        fi
        echo "==> ${HOST:-This Mac} is not a registered host — Homebrew + Stow (for a registered one: --host <name>)"
        return 1
    fi
    [[ "$CHOICE" != nix ]] || return 0
    if ! { : </dev/tty; } 2>/dev/null; then
        echo "==> $HOST is registered for Nix, but there is no terminal to ask — Homebrew + Stow (re-run with --nix)"
        return 1
    fi
    printf '==> %s is in nix/hosts/hosts.toml. Set it up with Nix (nix-darwin + Home Manager)\n    instead of Homebrew + Stow? [Y/n] ' "$HOST"
    read -r answer </dev/tty || answer=""
    [[ ! "$answer" =~ ^[Nn] ]]
}

main() {
    parse_args "$@"
    echo "==> Bootstrapping dotfiles..."

    # ── 1. Xcode Command Line Tools (macOS only) ───────────
    if [[ "$(uname -s)" == "Darwin" ]] && ! xcode-select -p &>/dev/null; then
        echo "==> Installing Xcode Command Line Tools..."
        xcode-select --install
        echo "    Waiting for Xcode CLT installation to complete..."
        until xcode-select -p &>/dev/null; do
            sleep 5
        done
    fi

    # ── 2. Clone dotfiles ──────────────────────────────────
    if [[ ! -d "$DOTFILES" ]]; then
        echo "==> Cloning dotfiles..."
        git clone "$REPO" "$DOTFILES"
    else
        echo "==> Dotfiles already cloned at $DOTFILES"
        cd "$DOTFILES" && git pull --ff-only 2>/dev/null || echo "WARNING: git pull failed — local checkout may be out of date (diverged branch?)"
    fi

    # ── 3. Nix path for registered hosts ───────────────────
    # bootstrap-nix.sh installs Nix and runs the first switch; Home Manager leaves existing
    # Stow links alone until the cutover (_docs/workstation-cutover.md).
    if want_nix; then
        echo "==> Handing over to _install/bootstrap-nix.sh $HOST"
        exec /bin/bash "$DOTFILES/_install/bootstrap-nix.sh" "$HOST"
    fi

    # ── 4. Homebrew + core tools ───────────────────────────
    if ! command -v brew &>/dev/null; then
        echo "==> Installing Homebrew..."
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        if [[ -f "/opt/homebrew/bin/brew" ]]; then
            eval "$(/opt/homebrew/bin/brew shellenv)"
        elif [[ -f "/home/linuxbrew/.linuxbrew/bin/brew" ]]; then
            eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
        fi
    fi
    echo "==> Installing just + stow..."
    brew install just stow

    # ── 5. Hand off to just ────────────────────────────────
    echo "==> Running full setup..."
    cd "$DOTFILES"
    just all

    echo ""
    echo "==> Bootstrap complete! Open a new shell to apply changes."
}

# Everything runs inside main(), so a truncated `curl | bash` download executes nothing.
# `; exit` on the same line: bash never reads past it, even if the pull changed this file.
main "$@"; exit
