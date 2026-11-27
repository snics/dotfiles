{
  pkgs,
  pkgsUnstable,
  lib,
}:

# herdrctx and kimi-cli are unavailable on both pinned channels. gemini-cli is marked for
# removal in nixpkgs (replaced by Antigravity CLI), so servers don't get it.
[
  pkgsUnstable.claude-code
  pkgsUnstable.codex
]
