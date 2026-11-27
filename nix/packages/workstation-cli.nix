{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  age
  dockutil
  gnupg
  mackup
  mas
  openssh # Also provides ssh-copy-id.
  pass
  pwgen
  reattach-to-user-namespace
  revolver
  socat
  sops
  sshpass
  yubikey-manager # Homebrew: ykman
  zapp
]
++ [ pkgsUnstable.gemini-cli ]
