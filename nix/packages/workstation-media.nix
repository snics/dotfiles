{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  chafa
  ffmpeg
  ghostscript
  imagemagick
  pandoc
  pdfcraft-cli
  photocraft-cli
  poppler-utils # Homebrew: poppler
  woff2
]
