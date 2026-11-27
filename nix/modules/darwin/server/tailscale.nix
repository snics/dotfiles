{
  config,
  dotlib,
  host,
  lib,
  pkgs,
  ...
}:
let
  tailscaledLabel = "com.tailscale.tailscaled";
  prefsLabel = "com.dotfiles.tailscale-prefs";
  hasAuthKey = dotlib.hasSecret host "tailscale";
  runtimeInputs = [
    config.services.tailscale.package
    pkgs.coreutils
    pkgs.jq
  ];
  prefs = lib.escapeShellArgs [
    "--ssh"
    "--advertise-exit-node"
    "--advertise-routes=${lib.concatStringsSep "," host.tailscaleRoutes}"
    "--hostname=${host.name}"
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
      state="$(timeout 5s tailscale status --json --peers=false 2>/dev/null | jq -er .BackendState)" || exit 0
      case "$state" in
        Running) exec timeout 15s tailscale set ${prefs} ;;
        ${lib.optionalString hasAuthKey ''
          NeedsLogin)
            authkey=${lib.escapeShellArg config.sops.secrets."tailscale/authkey".path}
            if [[ -s "$authkey" ]]; then
              exec timeout 30s tailscale up --timeout=20s --auth-key="file:$authkey" ${prefs}
            fi
            ;;
        ''}
      esac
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

  # Reconcile after a switch and on a timer so interactive enrollment and
  # temporary outages don't require another activation.
  launchd.daemons.tailscale-prefs.serviceConfig = {
    Label = prefsLabel;
    ProgramArguments = [ (lib.getExe reconcile) ];
    RunAtLoad = true;
    StartInterval = 60;
    ProcessType = "Background";
    StandardErrorPath = "/var/log/dotfiles-tailscale-prefs.log";
  };

  # nix-darwin#1688: a switch can leave the installed daemon unloaded.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if ! /bin/launchctl print system/${tailscaledLabel} >/dev/null 2>&1; then
      /bin/launchctl bootstrap system /Library/LaunchDaemons/${tailscaledLabel}.plist ||
        echo 'Could not bootstrap tailscaled; check its LaunchDaemon.' >&2
    fi
    /bin/launchctl kickstart system/${prefsLabel} >/dev/null 2>&1 || true
  '';
}
