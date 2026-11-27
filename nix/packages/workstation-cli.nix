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
# Antigravity CLI (`agy`) replaces Gemini CLI, which Google retired in June 2026.
++ [ pkgsUnstable.antigravity-cli ]
