{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  chafa
  exiv2
  ghostscript
  imagemagick
  netpbm
  pandoc
  pngcheck
  poppler-utils # Homebrew: poppler
  vbindiff
  woff2
]
