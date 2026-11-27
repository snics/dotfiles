# Login-shell plumbing shared by all hosts.
_: {
  programs.zsh = {
    enable = true;
    enableGlobalCompInit = false; # zimfw runs compinit itself (zsh/.zshrc)
    enableBashCompletion = false;
  };

  # Login shells get the Nix profiles from nix-darwin's set-environment (environment.systemPath),
  # sourced by /etc/bashrc (sh -lc, bash -l: /etc/profile reads it) and /etc/zshenv. Not from
  # /etc/paths.d: path_helper skips symlinked entries there, and nix-darwin's /etc files are links.
}
