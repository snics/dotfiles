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
        text = builtins.readFile ./ai-browser/install.sh;
      };
    in
    {
      home.packages = [ agent-browser ];
      launchd.agents.agent-browser-install = {
        enable = true;
        config = {
          Label = "com.dotfiles.agent-browser-install";
          ProgramArguments = [
            (lib.getExe install)
            (lib.getExe agent-browser)
            agent-browser.version
            profileDir
            browserConfig
          ];
          EnvironmentVariables.PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
          ThrottleInterval = 300;
          ProcessType = "Background";
        };
      };
    };
}
