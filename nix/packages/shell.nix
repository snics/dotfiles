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
  nushell
  sesh
  starship
  tmux
  zoxide
  zsh
]
# herdr's config and plugins track its latest release (see git.nix).
++ [ pkgsUnstable.herdr ]
