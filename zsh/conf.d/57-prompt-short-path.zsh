# Short prompt path for training material and screen sharing (decided 2026-12-16).
#
# In ~/Projects/Talks and ~/Projects/Workshop the course folders are long
# ("Entwickeln & Betreiben von Software mit Docker + Kubernetes/K8S Pods"), so
# there the Starship directory shows only the last two folders, with a school
# icon:   󰑴 12. GitOps mit Fleet/fleet-workshop
# `present` turns the same short path on in every directory of this shell (tab),
# e.g. while sharing the screen; `present off` turns it off again.
#
# Starship has no per-path settings, so the short variant is a second config
# derived from the real one (only [directory] differs) and selected through
# STARSHIP_CONFIG, which starship reads on every prompt. The variant is
# regenerated whenever starship.toml is newer, so it never needs editing.

autoload -Uz add-zsh-hook

typeset -g _short_path_base=${STARSHIP_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml}
typeset -g _short_path_config=${XDG_CACHE_HOME:-$HOME/.cache}/starship/short-path.toml
typeset -ga _short_path_roots=("$HOME/Projects/Talks" "$HOME/Projects/Workshop")
typeset -gi _short_path_present=0

# Writes the variant: last two folders, no "…/", the icon in front of the path.
_short_path_generate() {
  [[ -r $_short_path_base ]] || return 1
  [[ -s $_short_path_config && $_short_path_config -nt $_short_path_base ]] && return 0
  mkdir -p "${_short_path_config:h}" || return 1
  local tmp="$_short_path_config.$$"
  command awk -v q="'" '
    /^\[/ { in_dir = ($0 == "[directory]") }
    in_dir && /^truncation_length *=/ { print "truncation_length = 2"; next }
    in_dir && /^truncation_symbol *=/ { print "truncation_symbol = " q q; next }
    in_dir && $0 ~ ("^(repo_root_)?format *= *" q) { sub("= *" q, "= " q "[󰑴 ](mauve)") }
    { print }
  ' "$_short_path_base" >| "$tmp" &&
    command grep -q '^truncation_length = 2$' "$tmp" &&
    command grep -q '󰑴' "$tmp" &&
    command mv -f "$tmp" "$_short_path_config" && return 0
  command rm -f "$tmp"
  return 1
}

_short_path_update() {
  local short=$_short_path_present root
  if (( ! short )); then
    for root in "${_short_path_roots[@]}"; do
      [[ $PWD == "$root" || $PWD == "$root"/* ]] && { short=1; break; }
    done
  fi
  if (( short )) && _short_path_generate; then
    export STARSHIP_CONFIG=$_short_path_config
  elif [[ $_short_path_base == ${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml ]]; then
    unset STARSHIP_CONFIG
  else
    export STARSHIP_CONFIG=$_short_path_base
  fi
}

# present [on|off] — short path everywhere in this shell; no argument toggles.
present() {
  case ${1:-toggle} in
    on)     _short_path_present=1 ;;
    off)    _short_path_present=0 ;;
    toggle) (( _short_path_present ^= 1 )) ;;
    *)      print -u2 "usage: present [on|off]"; return 2 ;;
  esac
  _short_path_update
  if (( _short_path_present )); then
    print "Presentation mode on: short path in every directory (present off to end)."
  else
    print "Presentation mode off."
  fi
}

add-zsh-hook chpwd _short_path_update
_short_path_update
