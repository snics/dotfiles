{
  pkgs,
  pkgsUnstable,
  lib,
  ...
}:
let
  packageArgs = { inherit pkgs pkgsUnstable lib; };
in
{
  home.packages =
    import ../../../packages/dev.nix packageArgs
    ++ import ../../../packages/ai.nix packageArgs
    ++ import ../../../packages/security.nix packageArgs
    # Not a multiplexer for people any more (herdr is): `just deploy` runs fleet-apply in a
    # detached tmux session so a dropped SSH or Tailscale restart cannot kill it.
    ++ [ pkgs.tmux ];

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    enableZshIntegration = false; # Zim loads the zsh hook.
  };
}
