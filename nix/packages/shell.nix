{
  pkgs,
  pkgsUnstable,
  lib,
}:
with pkgs;
[
  atuin
  bash
  fzf
  (pkgs.herdr or pkgsUnstable.herdr)
  nushell
  sesh
  starship
  tmux
  zoxide
  zsh
]
