{
  host,
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
{
  home-manager.users.${host.user} =
    { config, ... }:
    let
      inherit (pkgsUnstable) agent-browser;
      profileDir = "${config.home.homeDirectory}/.local/share/agent-browser";
      browserConfig = builtins.toJSON {
        headed = false;
        profile = "${profileDir}/default";
      };
      install = pkgs.writeShellApplication {
        name = "agent-browser-install";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          umask 077
          mkdir -p "$HOME/Library/Logs" ${lib.escapeShellArg profileDir}
          exec >>"$HOME/Library/Logs/agent-browser-install.log" 2>&1

          # User-level defaults are available to callers outside login shells.
          # Keep the file writable for agent-browser's config commands.
          config="$HOME/.agent-browser/config.json"
          if [[ ! -e "$config" && ! -L "$config" ]]; then
            mkdir -p "$HOME/.agent-browser"
            (set -C; printf '%s\n' ${lib.escapeShellArg browserConfig} >"$config") || [[ -e "$config" ]]
          fi

          # agent-browser 0.41 caches Chrome for Testing separately from profiles.
          app="Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
          for browser in "$HOME"/.agent-browser/browsers/chrome-*/{,chrome-mac-arm64/}"$app"; do
            [[ -x "$browser" ]] && exit 0
          done
          exec timeout --kill-after=10s 10m ${lib.getExe agent-browser} install
        '';
      };
    in
    {
      home.packages = [ agent-browser ];
      launchd.agents.agent-browser-install = {
        enable = true;
        config = {
          Label = "com.dotfiles.agent-browser-install";
          ProgramArguments = [ (lib.getExe install) ];
          EnvironmentVariables.PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
          ThrottleInterval = 300;
          ProcessType = "Background";
        };
      };
    };
}
