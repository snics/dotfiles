{
  config,
  dotlib,
  host,
  lib,
  pkgs,
  ...
}:
let
  prefsLabel = "com.dotfiles.tailscale-prefs";
  recoverTailscaled = builtins.readFile ./tailscale-recover.sh;
  hasAuthKey = dotlib.hasSecret host "tailscale";
  fleetKeys =
    if config.my.server.authorizedKeys == [ ] then
      ""
    else
      "/etc/ssh/nix_authorized_keys.d/${host.user}";
  runtimeInputs = [
    config.services.tailscale.package
    pkgs.coreutils
    pkgs.jq
  ];
  ready = pkgs.writeShellApplication {
    name = "tailscale-ready";
    inherit runtimeInputs;
    text = ''
      timeout 5s tailscale status --json --peers=false 2>/dev/null \
        | jq -e '.BackendState == "Running"' >/dev/null
    '';
  };
  reconcile = pkgs.writeShellApplication {
    name = "tailscale-reconcile";
    inherit runtimeInputs;
    text = ''
      ${recoverTailscaled}
      server_name=${lib.escapeShellArg host.name}
      server_routes=${lib.escapeShellArg (lib.concatStringsSep "," host.tailscaleRoutes)}
      authkey=${
        lib.escapeShellArg (if hasAuthKey then config.sops.secrets."tailscale/authkey".path else "")
      }
      state_dir=/var/db/dotfiles-tailscale
      # Quoted by hand: ShellCheck reads a bare `admin` as a command (SC2209). The registry
      # validates the name.
      server_user="${host.user}"
      fleet_keys=${lib.escapeShellArg fleetKeys}
      application_firewall=/usr/libexec/ApplicationFirewall/socketfilterfw
      pfctl=/sbin/pfctl
      sshd=/usr/sbin/sshd
      ssh_keyscan=/usr/bin/ssh-keyscan
      ssh_host_key=/etc/ssh/ssh_host_ed25519_key.pub
      ${builtins.readFile ./tailscale-reconcile.sh}
    '';
  };
in
{
  services.tailscale.enable = true;
  launchd.daemons.tailscaled.serviceConfig.KeepAlive = true;
  environment.systemPackages = [ ready ];

  sops.secrets = lib.mkIf hasAuthKey {
    "tailscale/authkey" = {
      sopsFile = dotlib.secretFile host "tailscale";
      key = "authkey";
      mode = "0400";
    };
  };

  # This root job survives an interrupted remote switch and
  # restores access even when postActivation never runs (nix-darwin #1688).
  # `command` (not ProgramArguments): nix-darwin then waits for /nix/store (wait4path). At boot
  # launchd loads daemons before the Nix volume is mounted; a raw store path fails with
  # "Missing executable" and launchd never starts the job again.
  launchd.daemons.tailscale-prefs.command = lib.getExe reconcile;
  launchd.daemons.tailscale-prefs.serviceConfig = {
    Label = prefsLabel;
    RunAtLoad = true;
    StartInterval = 60;
    ProcessType = "Background";
    StandardErrorPath = "/var/log/dotfiles-tailscale-prefs.log";
  };

  # Recover immediately on a completed switch, before Home Manager activation.
  system.activationScripts.postActivation.text = lib.mkBefore ''
    ${recoverTailscaled}
    # Bounded: kickstart waits for the spawn, and a job stuck in "spawn scheduled" would hang the
    # whole activation (seen in the lab). The job's StartInterval retries within a minute anyway.
    ${pkgs.coreutils}/bin/timeout 10s /bin/launchctl kickstart system/${prefsLabel} >/dev/null 2>&1 || true
  '';
}
