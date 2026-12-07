{
  pkgs,
  pkgsUnstable,
  lib,
}:

# herdrctx is unavailable on both pinned channels (workstations take it from Homebrew).
[
  pkgsUnstable.claude-code
  pkgsUnstable.codex
]
