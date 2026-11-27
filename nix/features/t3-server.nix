{
  config,
  host,
  lib,
  pkgs,
  ...
}:
let
  version = "0.1.14-nightly.20261127.5345";
  install = pkgs.writeShellApplication {
    name = "t3-install";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./t3-server/install.sh;
  };
  serve = pkgs.writeShellApplication {
    name = "t3-tailscale-serve";
    runtimeInputs = [
      config.services.tailscale.package
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./t3-server/serve.sh;
  };
in
{
  home-manager.users.${host.user} =
    { config, ... }:
    let
      inherit (config.home) homeDirectory;
      # The T3 service copies the installer's PATH into its own LaunchAgent.
      # Include the same profiles as /etc/paths.d/10-nix for provider CLIs.
      servicePath = "/etc/profiles/per-user/${host.user}/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    in
    {
      launchd.agents.t3-install = {
        enable = true;
        config = {
          Label = "com.dotfiles.t3-install";
          ProgramArguments = [
            (lib.getExe install)
            version
          ];
          EnvironmentVariables = {
            PATH = servicePath;
            T3CODE_HOME = "${homeDirectory}/.t3";
            T3CODE_INSTALL_BIN_DIR = "${homeDirectory}/.local/bin";
          };
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
          ThrottleInterval = 60;
          ProcessType = "Background";
        };
      };

      # The admin user may configure the open-source tailscaled via its socket.
      # Use foreground Serve so launchd unloads the route with this feature.
      # MagicDNS and HTTPS certificates must be enabled on the tailnet.
      # Pair as the logged-in user after Serve is up:
      #   ~/.local/bin/t3 pair --tailscale --tailscale-serve-port 443
      launchd.agents.t3-tailscale-serve = {
        enable = true;
        config = {
          Label = "com.dotfiles.t3-tailscale-serve";
          ProgramArguments = [ (lib.getExe serve) ];
          EnvironmentVariables.PATH = servicePath;
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 30;
          ProcessType = "Background";
        };
      };
    };
}
