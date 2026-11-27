# nix-darwin exposes the Nix profiles in /etc/zshenv and /etc/paths.d/10-nix.
# The checkout supplies the user's zsh startup files.
_: {
  programs.zsh.enable = false;
}
