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
    import ../../../packages/core-cli.nix packageArgs
    ++ import ../../../packages/shell.nix packageArgs
    ++ import ../../../packages/git.nix packageArgs;
}
