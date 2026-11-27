# Login-shell plumbing shared by all hosts.
{ host, ... }:
{
  programs.zsh = {
    enable = true;
    enableGlobalCompInit = false; # zimfw runs compinit itself (zsh/.zshrc)
    enableBashCompletion = false;
  };

  # path_helper reads /etc/paths.d in every login shell (sh -lc, bash -l, zsh -l), so
  # non-interactive callers (T3 Code's service, `ssh host 'sh -lc …'`) find Nix binaries.
  environment.etc."paths.d/10-nix".text = ''
    /etc/profiles/per-user/${host.user}/bin
    /run/current-system/sw/bin
    /nix/var/nix/profiles/default/bin
  '';
}
