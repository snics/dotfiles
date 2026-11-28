{
  lib,
  callPackage,
  fetchurl,
  stdenv,
}:
let
  releaseCli = callPackage ../release-cli.nix { };
  version = "2.11.1";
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
    aarch64-darwin = "ec90a0ddb088c0895a63fcfc69a1c5c360304ad644012c366b8c2c72983ddf13";
    aarch64-linux = "ad8da727d846cbb5f93fd44e37271eccdc8ec55c5d125e1ed2a292eeefe7a10d";
    x86_64-darwin = "5bff2fa0ccffa81e7db560b634a4a4ea15df6b8262ecd6b1e3900a16b46e0e18";
    x86_64-linux = "91fe77291b6e990a9b68e08efb03298683ef2c86f937cc4696707d88c6677fb5";
  };
  license = lib.licenses.asl20;
  postInstall = ''
    install -Dm644 ${licenseFile} "$out/share/licenses/pkgx/LICENSE.txt"
  '';
}
