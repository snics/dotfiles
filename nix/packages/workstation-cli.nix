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
  revolver
  socat
  sops
  sshpass
  television # tv
  yubikey-manager # Homebrew: ykman
  zapp
]
# Antigravity CLI (`agy`) replaces Gemini CLI, which Google retired in June 2026.
++ [ pkgsUnstable.antigravity-cli ]
