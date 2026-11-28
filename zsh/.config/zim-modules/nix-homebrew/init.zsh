# nix-homebrew Macs only (.zimrc: right after the homebrew module, `--if _nix_homebrew`).
#
# Zim's homebrew module has just put $HOMEBREW_PREFIX/bin and sbin in front of PATH again
# (`typeset -gU path=(…)`), whatever init.zsh was generated from. Move them back right behind the
# last Nix profile, where nix-darwin's login PATH has them, before the modules after this one
# resolve their tools at startup (zim-starship, zim-zoxide, …): they must find Nix's, as the
# finished shell does. What later modules prepend (asdf's shims) stays in front.
[[ -n ${HOMEBREW_PREFIX:-} ]] || return 0

() {
  local -a brew=($HOMEBREW_PREFIX/bin $HOMEBREW_PREFIX/sbin) rest
  local -i i last=0
  rest=(${path:|brew})
  for (( i = 1; i <= $#rest; i++ )); do
    [[ ${rest[i]} == (/nix/*|/run/current-system/*|/etc/profiles/per-user/*|$HOME/.nix-profile/*) ]] && last=i
  done
  (( last == 0 )) || path=(${rest[1,last]} ${brew:*path} ${rest[last+1,-1]})
}

# zim-starship caches `starship init zsh`, which calls the binary by its absolute path, and makes
# it again only when that binary is newer than the cache — never for a Nix store path (mtime 1970).
# A cache made while Homebrew's starship came first would keep calling it: drop it, once.
() {
  local f=${ZIM_HOME:-$HOME/.config/zim}/modules/zim-starship/starship-init.zsh
  [[ -r $f && -n ${commands[starship]:-} && ${commands[starship]} != $HOMEBREW_PREFIX/* ]] || return 0
  [[ $(<$f) == *"$HOMEBREW_PREFIX/bin/starship"* ]] && command rm -f -- $f $f.zwc
  return 0
}
