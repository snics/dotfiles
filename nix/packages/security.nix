{
  pkgs,
  pkgsUnstable,
  lib,
}:
# No gnupg on servers: nothing signs there (git signing is off, see
# modules/home/server/git.nix), and the cached build ships the pinentry-mac GUI.
[
  pkgs.gitleaks
]
