#!/usr/bin/env bash
#
# Set up Rex (superlogical.com/rex) on this Mac after the rex-app cask is
# installed (brew bundle, or nix-darwin's homebrew.casks) and ~/.config/rex is
# linked (`just rex` with Stow, Home Manager after the cutover).
#
#   rex.sh              config check + agent skill/hooks + config reload
#   rex.sh --settings   additionally apply the Rex.app settings
#                       (rex/.config/rex/scripts/apply-settings.lua)
#
# Idempotent. The agent step writes Rex's SessionStart hook into
# ~/.claude/settings.json and ~/.codex/hooks.json; claude/.claude/settings.json
# carries the same hook, so `just claude-sync` round-trips cleanly.
set -euo pipefail

apply_settings=false
for arg in "$@"; do
    case "$arg" in
        --settings) apply_settings=true ;;
        -h|--help) sed -n '3,14p' "$0"; exit 0 ;;
        *) echo "rex.sh: unknown argument: $arg" >&2; exit 2 ;;
    esac
done

if ! command -v rex &>/dev/null; then
    echo "  ERROR: rex not found on PATH — install the rex-app cask first (brew bundle)." >&2
    exit 1
fi

config="${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua"
if [[ ! -e "$config" ]]; then
    echo "  ERROR: $config is missing — link it first (just rex)." >&2
    exit 1
fi

echo "  → rex config check"
rex config check >/dev/null

# Pin the Claude Code target to ~/.claude: an agent session running this script
# (T3 Code) may export another CLAUDE_CONFIG_DIR.
echo "  → rex skill setup (Claude Code, Codex)"
# --session-naming: agents name their Rex session after their task (decided 2026-12-15).
CLAUDE_CONFIG_DIR="$HOME/.claude" rex skill setup --agent claude --agent codex --session-naming

if rex server status &>/dev/null; then
    echo "  → rex config reload"
    rex config reload >/dev/null
else
    echo "  (Rex server not running — Rex.app loads the config when it starts)"
fi

if [[ "$apply_settings" == true ]]; then
    # The script finds the connected Rex.app client itself.
    echo "  → applying Rex.app settings"
    if ! rex "do" "$HOME/.config/rex/scripts/apply-settings.lua"; then
        echo "  ERROR: Rex.app refused the settings (or is not open). Open Rex.app," >&2
        echo "         turn on Settings → General → Remote Control, then: just rex-settings" >&2
        exit 1
    fi
fi

echo "Done. Verify with: rex keymap && rex skill status"
echo "Codex asks once before it runs Rex's hook: approve it with /hooks in Codex."
