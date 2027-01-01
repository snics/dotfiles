# Local packages overlay: every nix/pkgs/<name>/default.nix becomes pkgs.<name>.
# Applied to the system package set and to pkgsUnstable (see lib/mkDarwin.nix).
final: prev:
let
  inherit (prev) lib;
  entries = builtins.readDir ./.;
  dirs = builtins.filter (n: entries.${n} == "directory") (builtins.attrNames entries);
in
builtins.listToAttrs (
  map (n: {
    name = n;
    value = final.callPackage (./. + "/${n}") { };
  }) dirs
)
// {
  # LLVM 23 rejects a pointer cast in gfxstream on macOS, which breaks Colima, Podman and krunkit.
  # Backport of NixOS/nixpkgs#607718; a no-op (so the binary cache applies) once nixpkgs has it.
  gfxstream =
    if
      prev.stdenv.hostPlatform.isDarwin
      && lib.versionAtLeast prev.stdenv.cc.version "23"
      && !lib.hasInfix "MacNative.m" (prev.gfxstream.postPatch or "")
    then
      prev.gfxstream.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace host/gl/glestranslator/EGL/MacNative.m \
            --replace-fail 'IOSurfaceRef* surface = (IOSurfaceRef*)iosurface;' \
              'IOSurfaceRef surface = (IOSurfaceRef)iosurface;'
        '';
      })
    else
      prev.gfxstream;

  # krr still needs Pydantic 1, whose test suite dies on startup (its old pytest 7 cannot load the
  # current pytest-timeout), and nixpkgs' new metadata check wants the PyPI name `robusta_krr`.
  # Skip those two checks; drop this once nixpkgs' krr builds again.
  krr =
    (prev.krr.override {
      python313Packages = prev.python313Packages.overrideScope (
        _: pyPrev: {
          pydantic_1 = pyPrev.pydantic_1.overridePythonAttrs { doCheck = false; };
        }
      );
    }).overrideAttrs
      { dontCheckPythonMetadata = true; };
}
