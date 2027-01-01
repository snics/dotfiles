{ lib, host, ... }:
let
  keyDir = ../../../keys/ssh + "/${host.user}";
  entries = if builtins.pathExists keyDir then builtins.readDir keyDir else { };
  keyFiles = lib.filter (name: entries.${name} == "regular" && lib.hasSuffix ".pub" name) (
    builtins.attrNames entries
  );
  contents = map (name: builtins.readFile (keyDir + "/${name}")) keyFiles;
  # Only lines that look like OpenSSH public keys count: a comment-only, garbled or pasted
  # private-key file must never switch password login off (that would lock us out).
  isPublicKey = line: builtins.match "(sk-)?(ssh|ecdsa)-[^ ]+ [A-Za-z0-9+/=]+( .*)?" line != null;
  authorizedKeys = lib.filter isPublicKey (
    map lib.trim (lib.concatMap (lib.splitString "\n") contents)
  );
  hasKeys = authorizedKeys != [ ];
  hasPrivateKey = lib.any (lib.hasInfix "PRIVATE KEY") contents;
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

    assertions = [
      {
        assertion = !hasPrivateKey;
        message = "nix/keys/ssh/${host.user}/ contains a PRIVATE KEY. Remove it from the repo (and its history) and rotate that key.";
      }
    ];
  };
}
