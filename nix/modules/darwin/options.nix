# `my.*` — facts about the current host for every darwin module.
{ lib, host, ... }:
{
  options.my = {
    host = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      default = host;
      description = "Normalised registry entry of this host (nix/hosts/hosts.toml, see nix/lib/default.nix).";
    };
    isServer = lib.mkOption {
      type = lib.types.bool;
      readOnly = true;
      default = host.role == "server";
      description = "Whether this host has the server role.";
    };
    isWorkstation = lib.mkOption {
      type = lib.types.bool;
      readOnly = true;
      default = host.role == "workstation";
      description = "Whether this host has the workstation role.";
    };
    homebrew.deferredCasks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Declared casks left out of this switch. A cask that is not installed yet runs its
        installer during activation, and a failure there stops the activation before Home
        Manager — so a Mac's first switch defers them and a second switch adds them.
      '';
    };
    dotfiles.path = lib.mkOption {
      type = lib.types.str;
      default = host.dotfilesPath;
      description = "Absolute path of the dotfiles checkout on this host (runtime path, never read at eval time).";
    };
  };
}
