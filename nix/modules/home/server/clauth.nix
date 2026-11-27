{
  config,
  host,
  lib,
  pkgs,
  ...
}:
let
  logDir = "${config.home.homeDirectory}/Library/Logs";
  daemon = pkgs.writeShellApplication {
    name = "clauth-daemon";
    text = ''
      shopt -s nullglob
      while :; do
        profiles=("$HOME/.clauth/profiles/"*/)
        if (( ''${#profiles[@]} > 0 )); then
          exec ${lib.getExe pkgs.clauth} daemon --standby
        fi
        sleep 10
      done
    '';
  };
in
{
  home.packages = [ pkgs.clauth ];

  # clauth rewrites profiles.toml. Seed the update guard before first enrollment.
  home.activation.prepareClauth =
    lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ]
      ''
        run mkdir -p ${lib.escapeShellArg logDir}
        if [[ ! -e "$HOME/.clauth/profiles.toml" && ! -L "$HOME/.clauth/profiles.toml" ]]; then
          run mkdir -m 700 -p "$HOME/.clauth"
          run /bin/sh -c 'umask 077; set -C; printf "profiles = []\nfallback_chain = []\n\n[update]\nauto_update = false\n" > "$1"' \
            _ "$HOME/.clauth/profiles.toml" || [[ -e "$HOME/.clauth/profiles.toml" ]]
        fi
      '';

  launchd.agents.clauth-daemon = {
    enable = true;
    config = {
      Label = "com.dotfiles.clauth-daemon";
      ProgramArguments = [ (lib.getExe daemon) ];
      EnvironmentVariables = {
        CLAUTH_NO_UPDATE = "1";
        PATH = "/etc/profiles/per-user/${host.user}/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      };
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 30;
      ProcessType = "Background";
      StandardOutPath = "${logDir}/clauth-daemon.log";
      StandardErrorPath = "${logDir}/clauth-daemon.log";
    };
  };
}
