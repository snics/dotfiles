{ lib, host, ... }:
let
  keyDir = ../../../keys/ssh + "/${host.user}";
  entries = if builtins.pathExists keyDir then builtins.readDir keyDir else { };
  keyFiles = lib.filter (name: entries.${name} == "regular" && lib.hasSuffix ".pub" name) (
    builtins.attrNames entries
  );
  authorizedKeys = lib.filter (key: key != "") (
    map (name: lib.trim (builtins.readFile (keyDir + "/${name}"))) keyFiles
  );
  hasKeys = authorizedKeys != [ ];
in
{
  options.my.server.authorizedKeys = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    readOnly = true;
    default = authorizedKeys;
    description = "Fleet public keys for the server's macOS user.";
  };

  config = {
    users.users.${host.user}.openssh.authorizedKeys.keys = authorizedKeys;

    services.openssh = {
      enable = true;
      extraConfig = ''
        PermitRootLogin no
        AllowUsers ${host.user}
      ''
      + lib.optionalString hasKeys ''
        PasswordAuthentication no
        KbdInteractiveAuthentication no
      '';
    };

    warnings = lib.optional (!hasKeys) (
      "${host.name}: SSH password authentication remains enabled. Run `just fleet-key` to add a public key under nix/keys/ssh/${host.user}/."
    );
  };
}
