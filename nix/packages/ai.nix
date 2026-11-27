{
  pkgs,
  pkgsUnstable,
  lib,
}:

# herdrctx and kimi-cli are unavailable on both pinned channels.
[
  pkgsUnstable.claude-code
  pkgsUnstable.codex
  pkgsUnstable.gemini-cli
]
