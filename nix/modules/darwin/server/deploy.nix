# Passwordless remote deploys without handing root to whatever else runs as the admin user
# (T3 Code agents, bots). sudo allows exactly one command, `fleet-apply <commit>`, and
# fleet-apply builds the exact signed, pushed commit from a root-owned clone.
# It accepts the active commit and its descendants. Older generations require a password.
#
# Merges made on GitHub are signed by GitHub, not by the deploy key: merge locally.
{
  config,
  lib,
  pkgs,
  host,
  ...
}:
let
  cfg = config.my.fleet;
  fleetApply = pkgs.writeShellApplication {
    name = "fleet-apply";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.flock
      pkgs.git
      # Default (binary-cached) gnupg: fleet-apply only verifies signatures, no pinentry.
      pkgs.gnupg
      pkgs.jq
    ];
    text = ''
      checkout=/var/lib/fleet/dotfiles
      current_system=/run/current-system
      system_profile=/nix/var/nix/profiles/system
      lock_path=/var/run/fleet-apply.lock
      repo_url=${lib.escapeShellArg cfg.repo}
      signers=${lib.escapeShellArg cfg.signers}
      host_name=${lib.escapeShellArg host.name}
      ${builtins.readFile ./fleet-apply.sh}
    '';
  };
in
{
  options.my.fleet = {
    repo = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/snics/dotfiles.git";
      description = "Repository fleet-apply deploys from (read-only, HTTPS).";
    };
    signers = lib.mkOption {
      type = lib.types.path;
      default = ../../../keys/gpg/deploy-signers.asc;
      description = "ASCII-armoured public keys whose signed commits fleet-apply accepts.";
    };
  };

  config = {
    environment.systemPackages = [ fleetApply ];

    # The only passwordless root command on servers (deploys run `sudo -n fleet-apply <sha>`).
    security.sudo.extraConfig = ''
      ${host.user} ALL=(root) NOPASSWD: /run/current-system/sw/bin/fleet-apply
    '';
  };
}
