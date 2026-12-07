# Pre-Zimfw initialization: environment variables and zstyles that
# plugins read during their init. Sourced explicitly before Zimfw.

# Editor
export EDITOR="nvim"

# herdr-lazy declarative plugin list (primary export in zsh/.zprofile so the
# herdr server inherits it; repeated here so non-login interactive shells get
# it too).
export HERDR_LAZY_LIST="${HERDR_LAZY_LIST:-$HOME/.dotfiles/herdr/.config/herdr/plugins.list}"

# True when this shell executes on behalf of an AI coding agent. One marker
# per tool (verified against installed binaries/source 2026-07):
#   CLAUDECODE / AI_AGENT        Claude Code (snapshots interactive zsh state!)
#   CODEX_THREAD_ID / CODEX_SANDBOX*  OpenAI Codex CLI
#   OPENCODE                     opencode
#   GEMINI_CLI                   Google Gemini CLI
#   CURSOR_AGENT                 Cursor CLI (CURSOR_TRACE_ID deliberately NOT
#                                checked: set in human Cursor terminals too)
#   AGENT                        emerging generic convention (opencode, Amp,
#                                Goose). NOTE: HERDR_ENV is the user's own
#                                multiplexer, never an agent marker.
_agent_shell() {
  [[ -n ${CLAUDECODE-}${AI_AGENT-}${AGENT-}${OPENCODE-}${CODEX_THREAD_ID-}${CODEX_SANDBOX-}${CODEX_SANDBOX_NETWORK_DISABLED-}${GEMINI_CLI-}${CURSOR_AGENT-} ]]
}

# Claude Code tags sessions it spawns itself with CLAUDE_CODE_CHILD_SESSION=1,
# which turns off transcript persistence (no --resume, no memory hooks). The
# marker can leak into human terminals through the launch chain (seen 2026-08:
# a herdr server started from inside an agent session passed it to every
# pane). A shell that sources .zshrc is never itself a spawned child session,
# and real child sessions get the marker injected directly into their process
# environment, so dropping it here is always safe. CLAUDECODE deliberately
# stays untouched: _agent_shell relies on it and genuine agent shells do
# source .zshrc. (Exception: herdr pane shells, see below.)
unset CLAUDE_CODE_CHILD_SESSION

# A herdr server that was once started from inside an agent session leaks
# CLAUDECODE and AI_AGENT into every pane it spawns, so _agent_shell misfires
# in human panes and the bat/eza/zoxide wrappers stay plain (seen 2026-08-30).
# Pane shells are direct children of the herdr server; genuine agent shells
# never are (their parent is the agent process), so scrubbing only when the
# parent is herdr leaves real agent shells — including ones running inside
# herdr panes — untouched. herdr-launch already scrubs before starting new
# servers; this covers panes of an already-dirty long-running server.
if [[ "$(ps -o comm= -p $PPID 2>/dev/null)" == *herdr* ]]; then
  unset CLAUDECODE AI_AGENT CLAUDE_CODE_SESSION_ID CLAUDE_CODE_ENTRYPOINT \
    CLAUDE_CODE_EXECPATH CLAUDE_PID CLAUDE_EFFORT CLAUDE_PLUGIN_DATA
fi

# True when a human is looking at this terminal — only then may replacement
# tools (bat, eza, chafa, zoxide) take over classic command names. False for
# pipes, redirects, scripts, and AI-agent shells. Checked at RUNTIME by the
# smart wrappers (cat, ls, tree, cd): agent harnesses may carry interactive
# functions into their shells, so load-time interactivity is not enough.
_pretty_tty() { [[ -t 1 && -o interactive ]] && ! _agent_shell }

# XDG Base Directory
export XDG_CONFIG_HOME="$HOME/.config"
export K9S_CONFIG_DIR="$HOME/.config/k9s"

# Catppuccin Mocha theme for zsh-syntax-highlighting
source ~/.dotfiles/zsh/themes/catppuccin_mocha-zsh-syntax-highlighting.zsh

# nix-homebrew (nix-darwin) owns Homebrew on this Mac: the prefix, the pinned taps and the
# Brewfile (nix/modules/darwin/workstation/homebrew.nix). Homebrew-only Macs and Linux never match.
_nix_homebrew() { [[ -e /opt/homebrew/.managed_by_nix_darwin ]] }

# Homebrew performance
if (( $+commands[brew] )) || [[ -x /opt/homebrew/bin/brew || -x /home/linuxbrew/.linuxbrew/bin/brew ]]; then
  # Skip auto-update before every install/upgrade (we run `brew update` explicitly in `update brew`)
  export HOMEBREW_NO_AUTO_UPDATE=1
  # Skip auto-cleanup after install (we run `brew cleanup` explicitly in `update brew`)
  export HOMEBREW_NO_INSTALL_CLEANUP=1
  # Use generated ~/.Brewfile so `brew bundle` works without --file. With nix-homebrew,
  # nix-darwin's Brewfile is the one (homebrew.global.brewfile exports HOMEBREW_BUNDLE_FILE).
  _nix_homebrew || export HOMEBREW_BUNDLE_FILE="$HOME/.Brewfile"
fi

# fzf config file (Catppuccin Mocha theming)
export FZF_DEFAULT_OPTS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/fzf/config"

# OMZ cache dir (required for docker/podman completion caching)
export ZSH_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
[[ -d "$ZSH_CACHE_DIR/completions" ]] || mkdir -p "$ZSH_CACHE_DIR/completions"

# ── Zim module zstyles (read during plugin init) ───────

# bat
zstyle ':zim:plugins:bat' theme 'Catppuccin-Mocha'

# eza
zstyle ':zim:plugins:eza' dirs-first 'yes'
zstyle ':zim:plugins:eza' header 'yes'
zstyle ':zim:plugins:eza' show-group 'yes'
zstyle ':zim:plugins:eza' icons 'yes'
zstyle ':zim:plugins:eza' size-prefix 'binary'
zstyle ':zim:plugins:eza' hyperlink 'yes'
