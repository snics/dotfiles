{
  pkgs,
  pkgsUnstable,
  lib,
}@packageArgs:

# Keep both versioned Python interpreters. The 3.13 environment owns python3
# and supplies NumPy, while the marketing skills installer needs python3.12.
lib.remove pkgs.python3 (import ./dev.nix packageArgs)
++ [
  pkgs.pkgx
  (pkgs.python313.withPackages (ps: [ ps.numpy ]))
  (lib.lowPrio pkgs.python312)
]
