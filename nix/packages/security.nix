{
  pkgs,
  pkgsUnstable,
  lib,
}:
[
  pkgs.gitleaks
  # No pinentry-mac.app: a passphrase prompt must stay in the terminal on headless Macs.
  (pkgs.gnupg.override { guiSupport = false; })
]
