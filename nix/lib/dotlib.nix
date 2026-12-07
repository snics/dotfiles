# Helpers shared by lib/, roles, modules and features (passed to every module as `dotlib`).
{ lib }:
rec {
  # Every regular *.nix file in `dir` except default.nix, sorted by name.
  # Role directories use it so a new module is added by adding a file.
  importDir =
    dir:
    let
      entries = builtins.readDir dir;
      isModule = n: entries.${n} == "regular" && lib.hasSuffix ".nix" n && n != "default.nix";
    in
    map (n: dir + "/${n}") (lib.sort lib.lessThan (lib.filter isModule (lib.attrNames entries)));

  # sops file of one secret group: nix/secrets/<host>/<group>.yaml
  secretFile = host: group: ../secrets + "/${host.name}/${group}.yaml";

  # A feature uses a secret group only once its file exists, so a new host's
  # first switch works before any secret has been created for it.
  hasSecret = host: group: builtins.pathExists (secretFile host group);
}
