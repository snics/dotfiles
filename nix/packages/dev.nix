{
  pkgs,
  pkgsUnstable,
  lib,
}:

# pkgx is unavailable on both pinned channels. Use direnv for project environments.
# Left out on servers on purpose: pandoc (large, document tooling), asdf (runtimes come from
# Nix; per-project versions via direnv/devShells), swift and numpy (Xcode / project envs).
with pkgs;
[
  bun
  cargo-binstall
  cargo-edit
  cargo-nextest
  cargo-zigbuild
  cloc
  delve
  dprint # used by git/hooks/format-staged
  go
  golangci-lint
  gopls
  lua5_4 # Homebrew's lua is 5.4; plain `lua` is 5.2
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
