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
    import ../../../packages/workstation-cli.nix packageArgs
    ++ import ../../../packages/workstation-dev.nix packageArgs
    ++ import ../../../packages/ai.nix packageArgs
    ++ import ../../../packages/security.nix packageArgs;

  # Homebrew installs the workstation's GUI apps.
  targets.darwin = {
    copyApps.enable = false;
    linkApps.enable = false;
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    enableZshIntegration = false; # Zim loads the zsh hook.
  };
}
