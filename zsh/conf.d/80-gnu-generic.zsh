# Fallback completions for tools without native zsh completion support.
# Uses zsh's built-in _gnu_generic which parses --help output on first
# tab-press (cached in-memory for the rest of the session).
# Zero startup cost, full fzf-tab compatibility.
#
# Only tools with standard --help output are listed here. Tools that use
# -h only (socat), non-standard formats (krr),
# or have no help at all (rename) are excluded — _gnu_generic
# cannot parse them.

() {
  local cmd
  local -a tools=(
    # DevOps / Cloud
    dockutil      # macOS dock management
    krunkit       # libkrun VM provider for podman
    mas           # Mac App Store CLI
    podman-compose # Podman Compose

    # Dev tools
    gopls         # Go language server
    hadolint      # Dockerfile linter
    claude        # Claude Code CLI (no official generator; cc/ccy aliases
                  # inherit this via zsh alias expansion, like k -> kubectl)

    # Security / Pentest
    sysdig        # System exploration

    # TUIs (minimal flags, but still nice to complete)
    lazygit       # Git TUI
    lazydocker    # Docker TUI
    tuicr         # Code-review TUI
    hunk          # Diff-review TUI

    # Utilities
    age           # File encryption (sops backend)
    chafa         # Terminal image renderer
  )

  for cmd in "${tools[@]}"; do
    # Only register if installed and no existing completion
    if (( $+commands[$cmd] )) && (( ! $+_comps[$cmd] )); then
      compdef _gnu_generic "$cmd"
    fi
  done
}
