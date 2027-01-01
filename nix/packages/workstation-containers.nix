{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  act
  container # Apple's container CLI, formerly a Homebrew cask.
  ctop
  dive
  (docker.override {
    buildxSupport = true;
    composeSupport = true;
  })
  docker-compose # Also expose the standalone docker-compose command.
  hadolint
  krunkit
  lazydocker
  lima
  podman
  podman-compose
  qemu
  skopeo
  trivy
]
