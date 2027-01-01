{
  lib,
  callPackage,
  stdenv,
}:
let
  releaseCli = callPackage ../release-cli.nix { };
  version = "0.25.0";
  inherit (stdenv.hostPlatform) isDarwin;
  cpu = stdenv.hostPlatform.parsed.cpu.name;
  directory =
    if isDarwin then
      "photocraft-cli-${version}-macos-universal"
    else
      "photocraft-${version}-linux-${cpu}";
  extension = if isDarwin then "zip" else "tar.gz";
  darwinHash = "31c7461aa5e13f9af83cf74a3ed27e56e3428022d7e29f8ea6493c740ad89972";
in
releaseCli {
  inherit version;
  pname = "photocraft-cli";
  url = "https://github.com/storytold/photocraft/releases/download/v${version}/${directory}.${extension}";
  hashes = {
    aarch64-darwin = darwinHash;
    aarch64-linux = "0753be65ebcd8dff09de01ce4498232b17230e88925f7094bcd16e9f1fb0d79e";
    x86_64-darwin = darwinHash;
    x86_64-linux = "3fa2fd2bd61b9ed7703b2a7fabf7fe374d3dbf2318388fcf30605d076392038c";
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
