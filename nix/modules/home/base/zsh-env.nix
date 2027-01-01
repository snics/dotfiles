# nix-darwin exposes the Nix profiles in /etc/zshenv (and /etc/bashrc for sh/bash).
# The checkout supplies the user's zsh startup files.
_: {
  programs.zsh.enable = false;
}
