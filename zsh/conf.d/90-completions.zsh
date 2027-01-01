# Extra completions (bashcompinit-based, must load after compinit)
autoload -U +X bashcompinit && bashcompinit

if (( $+commands[brew] )) && [[ -n "${HOMEBREW_PREFIX:-}" ]]; then
  [[ -x "$HOMEBREW_PREFIX/bin/mc" ]] && complete -o nospace -C "$HOMEBREW_PREFIX/bin/mc" mc

  # Google Cloud SDK
  [[ -f "$HOMEBREW_PREFIX/Caskroom/gcloud-cli/latest/google-cloud-sdk/completion.zsh.inc" ]] && \
    source "$HOMEBREW_PREFIX/Caskroom/gcloud-cli/latest/google-cloud-sdk/completion.zsh.inc"
fi

# OpenTofu comes from Homebrew or from Nix (nix-darwin workstations, the Docker image).
(( $+commands[tofu] )) && complete -o nospace -C "$commands[tofu]" tofu

# Jujutsu (jj) dynamic completions — context-aware (branches, revsets, etc.)
# Overrides the static _jj from Homebrew site-functions.
if (( $+commands[jj] )); then
  source <(COMPLETE=zsh jj)
fi

# Zed CLI completions (static clap script — cached to avoid spawning zed on
# every shell; regenerated only when the zed binary is newer than the cache).
if (( $+commands[zed] )); then
  _zed_comp="$ZSH_CACHE_DIR/completions/_zed"
  if [[ ! -s "$_zed_comp" || "$commands[zed]" -nt "$_zed_comp" ]]; then
    zed --completions zsh >| "$_zed_comp" 2>/dev/null
  fi
  [[ -s "$_zed_comp" ]] && source "$_zed_comp"
  unset _zed_comp
fi

# rex completions come with the rex-app cask (Homebrew generates
# share/zsh/site-functions/_rex), which compinit already finds on fpath.
