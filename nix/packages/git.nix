{
  pkgs,
  pkgsUnstable,
  lib,
}:
with pkgs;
[
  bfg-repo-cleaner
  delta
  gh
  git
  git-filter-repo
  git-lfs
  glab
  jjui
  jujutsu
  lazygit
  lefthook
]
# Tools whose configs in this repo track their latest release (worktrunk, hunk, tuicr)
# come from unstable on every host; the stable 26.05 builds reject newer config keys.
++ [
  pkgsUnstable.hunk
  pkgsUnstable.tuicr
  pkgsUnstable.worktrunk
]
