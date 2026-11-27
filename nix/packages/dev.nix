{
  pkgs,
  pkgsUnstable,
  lib,
}:

# pkgx is unavailable on both pinned channels. Use direnv for project environments.
with pkgs;
[
  bun
  cargo-binstall
  cargo-edit
  cargo-nextest
  cargo-zigbuild
  cloc
  delve
  go
  golangci-lint
  gopls
  lua
  nodejs_24
  oxfmt
  oxlint
  pnpm
  python3
  rustup
  shellcheck
  stylua
  taplo
  uv
  yamllint
  yarn
]
