{ ... }: {
  # Enable Touch ID for `sudo` via /etc/pam.d/sudo_local.
  # nix-darwin writes the sudo_local file, which macOS Sequoia+ reads in
  # addition to /etc/pam.d/sudo (preserves Touch ID across macOS updates).
  security.pam.services.sudo_local.touchIdAuth = true;
}
