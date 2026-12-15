#!/usr/bin/env bash
#
# Remove clauth (multi-account manager for Claude Code) from this Mac (2026-12).
#
#   clauth-remove.sh          dry run: show what would be removed
#   clauth-remove.sh --yes    do it
#
# Removes: the launchd agent com.dotfiles.clauth-daemon and any running daemon,
# the clauth MCP server and the clauth@clauth plugin + marketplace from every
# Claude home (~/.claude and T3 Code's per-account homes), the cargo-installed
# binary, ~/.clauth (profiles.toml and logs archived first) and
# ~/Library/Application Support/clauth.
#
# Never touched: the login Keychain. clauth mirrored its active profile into
# Claude Code's own Keychain item; that item is the live Claude login, so it
# stays. Running Claude sessions keep their already-started `clauth mcp` child
# until they end — restart them afterwards.
set -euo pipefail

yes=false
for arg in "$@"; do
    case "$arg" in
        --yes) yes=true ;;
        -h|--help) sed -n '3,17p' "$0"; exit 0 ;;
        *) echo "clauth-remove.sh: unknown argument: $arg" >&2; exit 2 ;;
    esac
done

run() {
    if [[ "$yes" == true ]]; then
        "$@" || echo "    (failed, continuing: $*)"
    else
        printf '  would run:'; printf ' %q' "$@"; printf '\n'
    fi
}
say() { printf '\n== %s\n' "$*"; }

# ── 1. Daemon ───────────────────────────────────────────────
say "daemon"
label="com.dotfiles.clauth-daemon"
plist="$HOME/Library/LaunchAgents/$label.plist"
if launchctl print "gui/$(id -u)/$label" &>/dev/null; then
    run launchctl bootout "gui/$(id -u)/$label"
fi
[[ -e "$plist" ]] && run rm "$plist"
if pgrep -qf '(^|/)clauth daemon'; then
    run pkill -f '(^|/)clauth daemon'
fi

# ── 2. Claude homes: MCP server + plugin ────────────────────
say "Claude Code homes (MCP server, plugin, marketplace)"
homes=("$HOME/.claude")
for h in "$HOME"/.t3/userdata/providers/claudeAgent/*/home; do
    [[ -d "$h" ]] && homes+=("$h")
done
for home in "${homes[@]}"; do
    echo "  $home"
    if ! command -v claude &>/dev/null; then
        echo "    claude CLI not found — skipped"
        continue
    fi
    # The default home keeps user-scope MCP servers in ~/.claude.json and must run
    # without CLAUDE_CONFIG_DIR (with it, claude reads <dir>/.claude.json instead).
    if [[ "$home" == "$HOME/.claude" ]]; then
        json="$HOME/.claude.json"
        cl=(env -u CLAUDE_CONFIG_DIR claude)
    else
        json="$home/.claude.json"
        cl=(env CLAUDE_CONFIG_DIR="$home" claude)
    fi
    if [[ -f "$json" ]] && grep -q '"clauth"' "$json"; then
        run "${cl[@]}" mcp remove clauth -s user
    fi
    if [[ -f "$home/settings.json" ]] && grep -q 'clauth@clauth' "$home/settings.json"; then
        run "${cl[@]}" plugin uninstall clauth@clauth
    fi
    if [[ -f "$home/settings.json" ]] && grep -q '"clauth"' "$home/settings.json"; then
        run "${cl[@]}" plugin marketplace remove clauth
    fi
done

# ── 3. Binary and data ──────────────────────────────────────
say "binary and data"
if command -v cargo &>/dev/null && cargo install --list 2>/dev/null | grep -q '^clauth '; then
    run cargo uninstall clauth
fi
if [[ -d "$HOME/.clauth" ]]; then
    archive="$HOME/.local/state/clauth-removed-$(date +%Y%m%d).tar.gz"
    run mkdir -p "$HOME/.local/state"
    run tar -czf "$archive" -C "$HOME" .clauth/profiles.toml .clauth/clauth.log .clauth/daemon.log
    run rm -rf "$HOME/.clauth"
fi
[[ -e "$HOME/Library/Application Support/clauth" ]] && run rm -rf "$HOME/Library/Application Support/clauth"

if [[ "$yes" == true ]]; then
    echo
    echo "Done. Restart running Claude Code sessions so they drop the old clauth MCP server."
else
    echo
    echo "Dry run — nothing changed. Run again with --yes to apply."
fi
