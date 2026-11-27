_: {
  environment.enableAllTerminfo = true;
  documentation.enable = false;

  # Tailscale grants and the UniFi gateway control network access.
  # Keep the application firewall off for unsigned binaries in /nix/store.
  networking.applicationFirewall.enable = false;
}
