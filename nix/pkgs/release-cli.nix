{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  unzip,
}:
{
  pname,
  version,
  url,
  hashes,
  license,
  executable ? pname,
  binary ? executable,
  postInstall,
}:
stdenvNoCC.mkDerivation (
  {
    inherit pname version postInstall;
    src = fetchurl {
      inherit url;
      sha256 = hashes.${stdenv.hostPlatform.system};
    };
    sourceRoot = ".";
    nativeBuildInputs =
      lib.optional stdenv.hostPlatform.isLinux autoPatchelfHook
      ++ lib.optional (lib.hasSuffix ".zip" url) unzip;
    buildInputs = lib.optional stdenv.hostPlatform.isLinux stdenv.cc.cc.lib;
    installPhase = ''
      runHook preInstall
      install -Dm755 ${lib.escapeShellArg binary} "$out/bin/${executable}"
      runHook postInstall
    '';
    meta = {
      inherit license;
      mainProgram = executable;
      platforms = builtins.attrNames hashes;
    };
  }
  // lib.optionalAttrs stdenv.hostPlatform.isDarwin {
    # Preserve the signature on the upstream Mach-O executable.
    dontStrip = true;
  }
)
