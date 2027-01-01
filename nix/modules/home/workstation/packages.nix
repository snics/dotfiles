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

  # GUI apps are Homebrew casks or system packages (modules/darwin/workstation/apps.nix).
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
