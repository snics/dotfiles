# ── Pre-Zimfw init ──────────────────────
source ~/.dotfiles/zsh/conf.d/00-init.zsh

# ── Homebrew ────────────────────────────
if _nix_homebrew && [[ -x "/opt/homebrew/bin/brew" ]]; then
  # nix-homebrew: the login PATH has Homebrew after the Nix profiles already (nix-darwin's
  # environment.systemPath); `brew shellenv` would put it first again. Keep its variables
  # (HOMEBREW_*, fpath, MANPATH, INFOPATH), not its PATH.
  _brew_path=$PATH
  eval "$(/opt/homebrew/bin/brew shellenv)"
  PATH=$_brew_path
  unset _brew_path
elif [[ -x "/opt/homebrew/bin/brew" ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x "/home/linuxbrew/.linuxbrew/bin/brew" ]]; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
elif (( $+commands[brew] )); then
  eval "$(command brew shellenv)"
elif [[ ! -t 0 || ${TERM:-dumb} == dumb ]]; then
  # An SSH command can request an interactive shell without a usable terminal.
  source ~/.dotfiles/zsh/conf.d/10-path.zsh
  return
fi

# ── Zimfw ───────────────────────────────
ZIM_HOME=~/.config/zim
ZDOTDIR=~/.config/zim
zstyle ':zim:zmodule' use 'degit'

if [[ ! -e ${ZIM_HOME}/zimfw.zsh ]]; then
  curl -fsSL --create-dirs -o ${ZIM_HOME}/zimfw.zsh \
    https://github.com/zimfw/zimfw/releases/latest/download/zimfw.zsh
fi
if [[ ! ${ZIM_HOME}/init.zsh -nt ${ZDOTDIR:-${HOME}}/.zimrc ]]; then
  source ${ZIM_HOME}/zimfw.zsh init -q
fi
# nix-homebrew Macs: Zim's homebrew module puts Homebrew in front of PATH again; the local module
# right after it (~/.config/zim-modules/nix-homebrew) moves it back behind the Nix profiles before
# any later module resolves a tool.
source ${ZIM_HOME}/init.zsh

# ── Configuration ───────────────────────
for conf in ~/.dotfiles/zsh/conf.d/[1-9]*.zsh(N); do
  source "$conf"
done
unset conf

alias claude-mem='bun "/Users/nico/.claude/plugins/marketplaces/thedotmack/plugin/scripts/worker-service.cjs"'
