#!/usr/bin/env bash
#
# Remove herdr and Ghostty from this Mac after the switch to Rex (2026-12).
#
#   herdr-remove.sh          dry run: show what would be stopped and removed
#   herdr-remove.sh --yes    do it
#
# Removes: running herdr sessions (their panes exit!), the herdr and herdrctx
# formulae and the j0urneyk tap, ~/.config/herdr (state archived first, the
# 1.5 GB of plugin builds are not), herdr's caches and state, the Stow links
# into herdr/ and ghostty/, the herdr agent-state hooks in
# ~/.claude/settings.json and ~/.codex/hooks.json (Rex's own hooks stay), and
# the Ghostty cask (Ghostty only hosted herdr; Rex is the terminal now).
#
# Run it from a Rex pane — never from inside herdr or Ghostty, which it quits.
set -euo pipefail

yes=false
force=false
for arg in "$@"; do
    case "$arg" in
        --yes) yes=true ;;
        --force) force=true ;;   # run even outside a Rex pane (e.g. from Terminal.app)
        -h|--help) sed -n '3,17p' "$0"; exit 0 ;;
        *) echo "herdr-remove.sh: unknown argument: $arg" >&2; exit 2 ;;
    esac
done

if [[ -n "${HERDR_ENV:-}" ]]; then
    echo "  ERROR: this shell runs inside herdr — stopping herdr would kill it mid-way." >&2
    echo "         Run it from a Rex pane or Terminal.app." >&2
    exit 1
fi

if [[ "$force" != true && -z "${REX_BLOCK:-}" ]]; then
    echo "  ERROR: run this from a Rex pane — it quits Ghostty and stops herdr." >&2
    echo "         (From Terminal.app: pass --force.)" >&2
    exit 1
fi

run() {
    if [[ "$yes" == true ]]; then
        "$@"
    else
        printf '  would run:'; printf ' %q' "$@"; printf '\n'
    fi
}

say() { printf '\n== %s\n' "$*"; }

# ── 1. Sessions ─────────────────────────────────────────────
say "herdr sessions"
if command -v herdr &>/dev/null; then
    herdr session list 2>/dev/null || true
    while read -r name status _; do
        [[ "$status" == running ]] || continue
        echo "  ! session '$name' is running — stopping it exits all its panes"
        echo "    (agents resume later with: claude --resume / codex resume)"
        run herdr session stop "$name"
    done < <(herdr session list 2>/dev/null | awk 'NR > 1 && NF >= 2 {print $1, $2}')
else
    echo "  herdr not installed"
fi

# ── 2. Archive the small state worth keeping ────────────────
say "archive herdr state"
archive="$HOME/.local/state/herdr-removed-$(date +%Y%m%d).tar.gz"
if [[ -d "$HOME/.config/herdr" ]]; then
    keep=()
    for f in session.json session-history.json sessions config.toml.bak-keybind-v2-1783546450; do
        [[ -e "$HOME/.config/herdr/$f" ]] && keep+=("$f")
    done
    if (( ${#keep[@]} )); then
        run mkdir -p "$HOME/.local/state"
        run tar -czf "$archive" -C "$HOME/.config/herdr" "${keep[@]}"
    fi
fi

# ── 3. Stow links and files ─────────────────────────────────
say "links, config, caches"
# Stow links into the retired packages (herdr-launch, the folded ~/.config/ghostty).
for link in "$HOME/.local/bin/herdr-launch" "$HOME/.config/ghostty"; do
    if [[ -L "$link" ]]; then
        run rm "$link"
    fi
done
for path in "$HOME/.config/herdr" "$HOME/.local/state/herdr" \
            "$HOME/.cache/herdr-launch" "$HOME/.cache/herdr-lazy" "$HOME/.cache/herdr-file-viewer" \
            "$HOME/Library/Caches/herdr-reviewr" "${ZSH_CACHE_DIR:-$HOME/.cache/zsh}/completions/_herdr" \
            "${ZSH_CACHE_DIR:-$HOME/.cache/zsh}/completions/herdr.bin"; do
    [[ -e "$path" || -L "$path" ]] && run rm -rf "$path"
done

# herdr-lazy's lock backups (plugins.lock.1-3) stay behind in the checkout as untracked files.
dotfiles="${DOTFILES:-$HOME/.dotfiles}"
if [[ -d "$dotfiles/herdr" ]] && [[ -z "$(git -C "$dotfiles" ls-files herdr)" ]]; then
    run rm -rf "$dotfiles/herdr"
fi

# ── 4. Agent hooks ──────────────────────────────────────────
say "agent hooks (herdr-agent-state.sh)"
strip_hooks() {  # <json file> — drop every hook command mentioning herdr-agent-state
    python3 -I - "$1" <<'PY'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
removed = 0
for event, groups in list(data.get("hooks", {}).items()):
    kept = []
    for group in groups:
        hooks = [h for h in group.get("hooks", []) if "herdr-agent-state" not in h.get("command", "")]
        removed += len(group.get("hooks", [])) - len(hooks)
        if hooks:
            group["hooks"] = hooks
            kept.append(group)
    data["hooks"][event] = kept
if removed:
    with open(path, "w") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
print(f"  {path}: removed {removed} herdr hook(s)")
PY
}
for file in "$HOME/.claude/settings.json" "$HOME/.codex/hooks.json"; do
    if [[ -f "$file" ]] && grep -q 'herdr-agent-state' "$file"; then
        if [[ "$yes" == true ]]; then
            cp "$file" "$file.bak-herdr-remove"
            strip_hooks "$file"
        else
            echo "  would remove the herdr-agent-state hook from $file (backup: $file.bak-herdr-remove)"
        fi
    fi
done
for script in "$HOME/.claude/hooks/herdr-agent-state.sh" "$HOME/.codex/herdr-agent-state.sh"; do
    [[ -e "$script" ]] && run rm "$script"
done

# ── 5. Homebrew ─────────────────────────────────────────────
say "Homebrew"
if command -v brew &>/dev/null; then
    for formula in j0urneyk/tap/herdrctx herdr; do
        brew list --formula "${formula##*/}" &>/dev/null && run brew uninstall --formula "$formula"
    done
    brew tap | grep -qx 'j0urneyk/tap' && run brew untap j0urneyk/tap
    if brew list --cask ghostty &>/dev/null; then
        run osascript -e 'quit app "Ghostty"'
        run brew uninstall --cask ghostty
    fi
fi

if [[ "$yes" == true ]]; then
    echo
    echo "Done. herdr and Ghostty are gone; herdr state archived in $archive (if there was any)."
    echo "Codex re-asks for its remaining hooks once (their position moved): /hooks."
else
    echo
    echo "Dry run — nothing changed. Run again with --yes to apply."
fi
