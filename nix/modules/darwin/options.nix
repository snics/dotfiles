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
    dotfiles.path = lib.mkOption {
      type = lib.types.str;
      default = host.dotfilesPath;
      description = "Absolute path of the dotfiles checkout on this host (runtime path, never read at eval time).";
    };
  };
}
