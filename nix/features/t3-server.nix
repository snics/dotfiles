# Pair as the fleet user after the agent publishes HTTPS on the tailnet.
# Warm the certificate first so T3's initial HTTPS probe reuses the existing mapping.
# dns_name=$(tailscale status --json --peers=false | jq -er '.Self.DNSName | rtrimstr(".")') &&
#   curl -fsS --noproxy '*' --retry 5 --retry-all-errors --retry-max-time 60 --max-time 10 \
#     "https://$dns_name/.well-known/t3/environment" >/dev/null &&
#   ~/.local/bin/t3 pair --base-dir "$HOME/.t3" --tailscale --tailscale-serve-port 443
{
  config,
  host,
  lib,
  pkgs,
  ...
}:
let
  version = "0.1.14-nightly.20261127.5345";
  # GitHub publishes the standalone CLI and its SHA-256 for each nightly.
  archive = pkgs.fetchurl {
    url = "https://github.com/pingdotgg/t3code/releases/download/v${version}/t3-${version}-darwin-arm64.tar.gz";
    hash = "sha256-erB92cGgyAts+31u9T02NSRMgUr4zIMAcKoKAQNJqC8=";
  };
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
      pkgs.curl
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
      # Include the same Nix profiles as the login PATH (environment.systemPath) for provider CLIs.
      servicePath = "/etc/profiles/per-user/${host.user}/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin:${homeDirectory}/.local/bin";
    in
    {
      launchd.agents.t3-install = {
        enable = true;
        config = {
          Label = "com.dotfiles.t3-install";
          ProgramArguments = [
            (lib.getExe install)
            version
            servicePath
            "${archive}"
          ];
          EnvironmentVariables = {
            PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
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
      # MagicDNS and HTTPS certificates must be enabled on the tailnet.
      launchd.agents.t3-tailscale-serve = {
        enable = true;
        config = {
          Label = "com.dotfiles.t3-tailscale-serve";
          ProgramArguments = [ (lib.getExe serve) ];
          EnvironmentVariables.PATH = servicePath;
          RunAtLoad = true;
          StartInterval = 30;
          ProcessType = "Background";
        };
      };
    };
}
