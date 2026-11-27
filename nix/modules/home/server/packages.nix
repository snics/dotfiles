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
    ++ import ../../../packages/security.nix packageArgs;

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    enableZshIntegration = false; # Zim loads the zsh hook.
  };
}
