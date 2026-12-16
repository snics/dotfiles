# Prompt variants: what Starship cannot tell by itself (decided 2026-12-16).
#
# Starship has no per-path or per-repo settings, so zsh selects a variant of
# zsh/.config/starship.toml through STARSHIP_CONFIG, which starship reads on
# every prompt. Each variant is the real config with a few lines swapped; it is
# written to ~/.cache/starship/ and regenerated whenever starship.toml is newer,
# so it never needs editing. The flags:
#   short  in ~/Projects/Talks and ~/Projects/Workshop (long course folders) or
#          after `present`: only the last two folders, with a school icon
#   wt     in a linked git worktree: a tree icon instead of the branch icon
#   kns    the Kubernetes namespace is dangerous (56-k8s-prompt.zsh):
#          a yellow warning triangle before it
#   kdef   no namespace set, so kubectl uses "default": triangle + "default"
# It also exports STARSHIP_SSH in SSH sessions: the user@host pill.
# All states and icons, rendered: _docs/prompt/README.md

autoload -Uz add-zsh-hook

typeset -g _prompt_base=${STARSHIP_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml}
typeset -g _prompt_cache=${XDG_CACHE_HOME:-$HOME/.cache}/starship
typeset -ga _prompt_short_roots=("$HOME/Projects/Talks" "$HOME/Projects/Workshop")
typeset -gi _prompt_present=0 _prompt_worktree=0

[[ -n $SSH_CONNECTION ]] && export STARSHIP_SSH="${USER:-$(id -un)}@${HOST%%.*}"

# Writes the variant for <flags> (joined with +) if it is missing or stale; path in $REPLY.
_prompt_variant_generate() {
  local flags=$1
  REPLY=$_prompt_cache/variant-${flags//+/-}.toml
  [[ -r $_prompt_base ]] || return 1
  [[ -s $REPLY && $REPLY -nt $_prompt_base ]] && return 0
  mkdir -p "$_prompt_cache" || return 1
  local tmp="$REPLY.$$"
  command awk -v q="'" -v flags="+$flags+" \
      -v school=$'\U000f0474' -v tree=$'\U000f0645' -v warn=$'\U000f0026' '
    function has(f) { return index(flags, "+" f "+") > 0 }
    /^\[/ { sec = $0; sub(/[ \t]*#.*/, "", sec) }
    sec == "[directory]" && has("short") && /^truncation_length *=/ { print "truncation_length = 2"; next }
    sec == "[directory]" && has("short") && /^truncation_symbol *=/ { print "truncation_symbol = " q q; next }
    sec == "[directory]" && has("short") && $0 ~ ("^(repo_root_)?format *= *" q) {
      sub("= *" q, "= " q "[" school " ](mauve)") }
    sec == "[git_branch]" && has("wt") && /^symbol *=/ { print "symbol = " q tree " " q; next }
    sec == "[kubernetes]" && (has("kns") || has("kdef")) && /^format *=/ {
      ns = has("kdef") ? "default" : "$namespace"
      print "format = " q "[│ ](surface2)[$symbol$context \\(]($style)[" warn " ](yellow)[" ns "\\)]($style) " q
      next }
    { print }
  ' "$_prompt_base" >| "$tmp" && command mv -f "$tmp" "$REPLY" && return 0
  command rm -f "$tmp"
  return 1
}

_prompt_worktree_check() {
  local -a dirs
  dirs=("${(@f)$(command git rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null)}")
  _prompt_worktree=0
  (( $#dirs == 2 )) && [[ $dirs[1] != "$dirs[2]" ]] && _prompt_worktree=1
}

_prompt_variant_update() {
  local -a f
  local root
  if (( _prompt_present )); then
    f+=(short)
  else
    for root in "${_prompt_short_roots[@]}"; do
      [[ $PWD == "$root" || $PWD == "$root"/* ]] && { f+=(short); break; }
    done
  fi
  (( _prompt_worktree )) && f+=(wt)
  case ${_k8s_prompt_warn-} in
    ns)      f+=(kns) ;;
    default) f+=(kdef) ;;
  esac
  if (( $#f )) && _prompt_variant_generate "${(j:+:)f}"; then
    export STARSHIP_CONFIG=$REPLY
  elif [[ $_prompt_base == ${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml ]]; then
    unset STARSHIP_CONFIG
  else
    export STARSHIP_CONFIG=$_prompt_base
  fi
}

# present [on|off] — short path in every directory of this shell; no argument toggles.
present() {
  case ${1:-toggle} in
    on)     _prompt_present=1 ;;
    off)    _prompt_present=0 ;;
    toggle) (( _prompt_present ^= 1 )) ;;
    *)      print -u2 "usage: present [on|off]"; return 2 ;;
  esac
  _prompt_variant_update
  if (( _prompt_present )); then
    print "Presentation mode on: short path in every directory (present off to end)."
  else
    print "Presentation mode off."
  fi
}

add-zsh-hook chpwd _prompt_worktree_check
add-zsh-hook precmd _prompt_variant_update
_prompt_worktree_check
