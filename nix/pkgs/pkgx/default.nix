{
  lib,
  callPackage,
  fetchurl,
  stdenv,
}:
let
  releaseCli = callPackage ../release-cli.nix { };
  version = "2.11.2";
  platform = if stdenv.hostPlatform.isDarwin then "darwin" else "linux";
  cpu = lib.replaceStrings [ "_" ] [ "-" ] stdenv.hostPlatform.parsed.cpu.name;
  suffix = lib.optionalString stdenv.hostPlatform.isLinux "-musl";
  licenseFile = fetchurl {
    url = "https://raw.githubusercontent.com/pkgxdev/pkgx/v${version}/LICENSE.txt";
    sha256 = "f9e73cf0b1182acbe4d2c623f9970c131c0be0d955bb0609cd98551eabf9f118";
  };
in
releaseCli {
  inherit version;
  pname = "pkgx";
  url = "https://github.com/pkgxdev/pkgx/releases/download/v${version}/pkgx-${version}%2B${platform}%2B${cpu}${suffix}.tar.gz";
  hashes = {
    aarch64-darwin = "95f0a4e6cc0f198f006892801446eb4a3f8299d8534a40447220f371a8bfc2cd";
    aarch64-linux = "d17a827f188705d5d2693240cda2bb09826ee4d72e8ff7fb7146bd0681fe096f";
    x86_64-darwin = "982a4c0248f831ae779fdf1c74e479e72fae9c083347180c89db2a7f76c403ec";
    x86_64-linux = "f32a4b5531a973dfa41112e85fc09a05e9b77741802233ff1eb621dd58f57849";
  };
  license = lib.licenses.asl20;
  postInstall = ''
    install -Dm644 ${licenseFile} "$out/share/licenses/pkgx/LICENSE.txt"
  '';
}
