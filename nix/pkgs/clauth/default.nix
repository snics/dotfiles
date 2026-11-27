{
  lib,
  fetchFromGitHub,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "clauth";
  version = "0.17.0";

  src = fetchFromGitHub {
    owner = "uwuclxdy";
    repo = "clauth";
    # Keep this in sync with _install/cargo-tools.list.
    rev = "df5410c6c51f878cef8a65e63936c79e5ad4740f";
    hash = "sha256-kJTivnRbk90Rwaydfjr0gUASOQhsbrnYbRYNWYAM95U=";
  };

  # The locked dependencies use macOS frameworks from the default Apple SDK.
  cargoHash = "sha256-g70g9pEfYnzrBuLn4qbJUCDkA6yQiAuOrG2KR1nsVe0=";

  # Limit release-build memory on the fleet's VM builders.
  env = {
    CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
    CARGO_PROFILE_RELEASE_LTO = "off";
  };

  # The upstream release test binary exceeded the eval VM's memory twice.
  doCheck = false;
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/clauth" --version
    runHook postInstallCheck
  '';

  meta = {
    description = "Manage multiple Claude Code accounts";
    homepage = "https://github.com/uwuclxdy/clauth";
    license = lib.licenses.mit;
    mainProgram = "clauth";
    platforms = lib.platforms.darwin ++ lib.platforms.linux;
  };
}
