# Load the updater only when invoked. Help and completion never launch tools.
# TODO: Revisit ZeroBrew once it supports casks and brew bundle.
# TODO: Offer a zapp update when a supported ZSA keyboard is connected over USB.
typeset -g _UPDATE_DARWIN_REBUILD=/run/current-system/sw/bin/darwin-rebuild

# 00-init.zsh defines this in a normal login.
(( $+functions[_nix_homebrew] )) || _nix_homebrew() { [[ -e /opt/homebrew/.managed_by_nix_darwin ]] }

_update_help() {
  print -r -- 'Usage: update [-y] [-d] [--list] [target...]
       outdated [target...]

  -y, --all       Install available updates except held items
  -d, --dock      Include a Dock rebuild after updates
  --list          Show candidates and holds without installing
  help, --help    Show this help

Targets
  brew            Homebrew formulae and casks
  mas             Mac App Store apps
  rust            Rust toolchain and cargo-tools.list crates
  nix             Nix flake inputs and a nix-darwin switch
  system          macOS Software Update
  asdf            asdf plugins
  nvim            Neovim plugins
  rex             Rex skill, hooks, and configuration
  plugins         Claude Code plugins from GitHub marketplaces
  skills          Agent skills and related configuration
  krew            kubectl plugins
  zsh             Zim framework and modules

Edit ~/.dotfiles/update-rules.conf to hold a version across runs.
On a fleet server, use just deploy.'
}

update() {
  emulate -L zsh
  local arg list=no managed_brew=no
  for arg in "$@"; do
    case "$arg" in
      help|-h|--help) _update_help; return 0 ;;
      --list) list=yes ;;
    esac
  done

  # deploy.nix installs fleet-apply into the system profile, regardless of PATH.
  if [[ $list == no ]] &&
     { [[ -x /run/current-system/sw/bin/fleet-apply || -x ${_UPDATE_DARWIN_REBUILD:h}/fleet-apply ]] ||
       (( $+commands[fleet-apply] )); }; then
    print -u2 -r -- 'Updates on this fleet server go through just deploy.'
    return 1
  fi
  if (( ! $+commands[python3] )); then
    print -u2 -r -- 'update requires Python 3.9 or later.'
    return 1
  fi

  _nix_homebrew && managed_brew=yes
  local scripts="${${(%):-%x}:A:h}/update"
  ZIM_HOME="${ZIM_HOME:-$HOME/.config/zim}" ZDOTDIR="${ZDOTDIR:-$HOME/.config/zim}" \
    command python3 -u -B -E -s "$scripts/command.py" "$_UPDATE_DARWIN_REBUILD" "$managed_brew" "$@"
}

outdated() {
  update --list "$@"
}

# Auto-registered by 70-functions.zsh.
_update() {
  local state
  _arguments -s \
    '(-y --all --list)'{-y,--all}'[Install available updates except held items]' \
    '(-d --dock)'{-d,--dock}'[Include a Dock rebuild]' \
    '(-y --all)--list[Show candidates and holds without installing]' \
    '(-h --help)'{-h,--help}'[Show help]' \
    '*:target:->targets'

  if [[ $state == targets ]]; then
    local -a targets=(
      'help:Show help' 'brew:Homebrew formulae and casks' 'rust:Rust toolchain and cargo tools'
      'asdf:asdf plugins' 'nvim:Neovim plugins' 'rex:Rex skill, hooks, and configuration'
      'plugins:Claude Code plugins' 'skills:Agent skills' 'krew:kubectl plugins' 'zsh:Zim framework'
    )
    [[ $OSTYPE == darwin* ]] && targets+=('system:macOS Software Update' 'mas:Mac App Store apps')
    if [[ -x $_UPDATE_DARWIN_REBUILD ]] &&
       { (( $+commands[nix] )) || [[ -x /run/current-system/sw/bin/nix ]]; }; then
      targets+=('nix:Nix flake inputs and a nix-darwin switch')
    fi
    _describe 'update target' targets
  fi
}
