{
  lib,
  callPackage,
  stdenv,
}:
let
  releaseCli = callPackage ../release-cli.nix { };
  version = "0.23.2";
  inherit (stdenv.hostPlatform) isDarwin;
  cpu = stdenv.hostPlatform.parsed.cpu.name;
  platform = if isDarwin then "macos-universal" else "linux-${cpu}";
  directory = "pdfcraft-cli-${version}-${platform}";
  extension = if isDarwin then "zip" else "tar.gz";
  darwinHash = "f071830bfe1db6511787296131abba08a6ba450a1871da2c10fe7b6377141bf4";
in
releaseCli {
  inherit version;
  pname = "pdfcraft-cli";
  url = "https://github.com/storytold/pdfcraft/releases/download/v${version}/${directory}.${extension}";
  hashes = {
    aarch64-darwin = darwinHash;
    aarch64-linux = "ded1d375cf279804524f76d2f1b5f5efd9303d5829231a01e54e5e57517d6ed6";
    x86_64-darwin = darwinHash;
    x86_64-linux = "39a39bffa0509b3579639c6588024a7bc3b5e749d7701a41ec41ddcc95b7e4d1";
  };
  binary = "${directory}/pdfcraft-cli";
  license = with lib.licenses; [
    mit
    asl20
  ];
  postInstall = ''
    mkdir -p "$out/share/licenses/pdfcraft-cli"
    cp -r ${directory}/LICENSE-* ${directory}/OFL-*.txt ${directory}/licenses \
      "$out/share/licenses/pdfcraft-cli/"
  '';
}
