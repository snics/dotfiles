# Local packages overlay: every nix/pkgs/<name>/default.nix becomes pkgs.<name>.
# Applied to the system package set and to pkgsUnstable (see lib/mkDarwin.nix).
final: _prev:
let
  entries = builtins.readDir ./.;
  dirs = builtins.filter (n: entries.${n} == "directory") (builtins.attrNames entries);
in
builtins.listToAttrs (
  map (n: {
    name = n;
    value = final.callPackage (./. + "/${n}") { };
  }) dirs
)
