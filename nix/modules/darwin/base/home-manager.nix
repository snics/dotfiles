# Home Manager runs as a nix-darwin module: one switch, one generation, one rollback.
# extraSpecialArgs (host, dotlib, pkgsUnstable, …) is set in lib/mkDarwin.nix.
_: {
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "hm-backup";
  };
}
