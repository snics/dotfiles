# `my.*` options for Home Manager modules (mirrors the darwin side).
{
  lib,
  host,
  osConfig ? { },
  ...
}:
{
  options.my.dotfiles.path = lib.mkOption {
    type = lib.types.str;
    default = osConfig.my.dotfiles.path or host.dotfilesPath;
    description = "Absolute path of the dotfiles checkout; targets of mkOutOfStoreSymlink links point into it.";
  };
}
