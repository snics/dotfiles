{
  lib,
  callPackage,
  stdenv,
}:
let
  releaseCli = callPackage ../release-cli.nix { };
  version = "0.22.0";
  inherit (stdenv.hostPlatform) isDarwin;
  cpu = stdenv.hostPlatform.parsed.cpu.name;
  platform = if isDarwin then "macos-universal" else "linux-${cpu}";
  directory = "pdfcraft-cli-${version}-${platform}";
  extension = if isDarwin then "zip" else "tar.gz";
  darwinHash = "d9b8a88070895e6d5ccf3cc53d1de353622b60bd8af993e1c3959b4be1caf0da";
in
releaseCli {
  inherit version;
  pname = "pdfcraft-cli";
  url = "https://github.com/storytold/pdfcraft/releases/download/v${version}/${directory}.${extension}";
  hashes = {
    aarch64-darwin = darwinHash;
    aarch64-linux = "88bb4d5a08d112a54fb01713c0fafd2f746afd8c5ec92c30bc4d35bad63bfaa4";
    x86_64-darwin = darwinHash;
    x86_64-linux = "c9420654f839b9fb7a84923bf0fcf2fb13d2aa847dba39c305d9138c6961fcfb";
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
