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
  (pkgs.hunk or pkgsUnstable.hunk)
  jjui
  jujutsu
  lazygit
  lefthook
  (pkgs.tuicr or pkgsUnstable.tuicr)
  worktrunk
]
