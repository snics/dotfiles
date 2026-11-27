{ lib, ... }:
{
  environment.enableAllTerminfo = true;
  documentation.enable = false;

  # Tailscale grants and the UniFi gateway control network access.
  # Keep the application firewall off for unsigned binaries in /nix/store.
  networking.applicationFirewall.enable = false;

  # A trusted Nix user is effectively root (it can add substituters or import unsigned
  # store paths). On servers the admin account also runs AI agents, so only root is trusted;
  # deploys go through `fleet-apply` (deploy.nix) instead.
  nix.settings.trusted-users = lib.mkForce [ "root" ];
}
