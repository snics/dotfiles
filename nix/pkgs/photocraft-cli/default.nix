{
  lib,
  callPackage,
  stdenv,
}:
let
  releaseCli = callPackage ../release-cli.nix { };
  version = "0.23.1";
  inherit (stdenv.hostPlatform) isDarwin;
  cpu = stdenv.hostPlatform.parsed.cpu.name;
  directory =
    if isDarwin then
      "photocraft-cli-${version}-macos-universal"
    else
      "photocraft-${version}-linux-${cpu}";
  extension = if isDarwin then "zip" else "tar.gz";
  darwinHash = "a6ecdc6d4add02881642bda0a0b191b4974118651f2ec5641dc71b2c3ff4b752";
in
releaseCli {
  inherit version;
  pname = "photocraft-cli";
  url = "https://github.com/storytold/photocraft/releases/download/v${version}/${directory}.${extension}";
  hashes = {
    aarch64-darwin = darwinHash;
    aarch64-linux = "fcc81c38ae62c72fa9f4fd1ec3d18396493ba261662792d6995cc35905ce71d2";
    x86_64-darwin = darwinHash;
    x86_64-linux = "4383aef67a07cc370ad250a6ed60015205d3e6c463faf3ff4b0f67b8178ccfc8";
  };
  binary = "${directory}/${lib.optionalString (!isDarwin) "bin/"}photocraft-cli";
  license = with lib.licenses; [
    mit
    asl20
  ];
  postInstall =
    if isDarwin then
      ''
        mkdir -p "$out/share/licenses/photocraft-cli"
        cp ${directory}/LICENSE-* ${directory}/OFL-*.txt ${directory}/{NOTICE,ATTRIBUTION.md} \
          "$out/share/licenses/photocraft-cli/"
      ''
    else
      ''
        mkdir -p "$out/share/licenses"
        cp -r ${directory}/share/doc/photocraft "$out/share/licenses/photocraft-cli"
      '';
}
