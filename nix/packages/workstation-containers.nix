{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  act
  clair
  container # Apple's container CLI, formerly a Homebrew cask.
  ctop
  dive
  (docker.override {
    buildxSupport = true;
    composeSupport = true;
  })
  docker-compose # Also expose the standalone docker-compose command.
  # Dockle's Darwin releases build without CGO. The Nix recipe includes Linux
  # storage drivers, which do not evaluate on macOS.
  (
    if stdenv.hostPlatform.isDarwin then
      dockle.overrideAttrs (old: {
        buildInputs = [ ];
        env = (old.env or { }) // {
          CGO_ENABLED = 0;
        };
      })
    else
      dockle
  )
  hadolint
  krunkit
  lazydocker
  lima
  podman
  podman-compose
  qemu
  reg
  skopeo
  trivy
]
