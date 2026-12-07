{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  asdf-vm # Homebrew: asdf
  pkl
]
# swift, krb5, gmp and freetds stay on Homebrew (features/dev-tools.nix): Homebrew keeps swift and
# krb5 off PATH (keg-only), while nixpkgs' swift would put its own clang ahead of Xcode's and MIT
# kinit ahead of Apple's; and Home Manager links no headers, so the libraries would not serve
# builds. Use a devShell where a build needs them from Nix.
