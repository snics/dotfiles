# Rex.app on a Mac mini (decided 2026-12-15): on macOS the Rex server only ships inside the app
# (`rex server install` is Linux/Windows only), so the mini runs Rex.app in its auto-login session
# and the MacBook connects to it (`rex hosts add mini ssh://admin@<host>`, over Tailscale).
# Servers have no Homebrew: the pinned DMG is fetched by Nix and installed into ~/Applications by
# a login agent. Sparkle updates are off — bump `version`/`build`/`hash` here and deploy instead
# (the cask `rex-app` shows the current release: `brew info --cask rex-app`).
# Workstations take Rex from the cask (modules/darwin/workstation/homebrew.nix), not from here.
{
  host,
  lib,
  pkgs,
  ...
}:
let
  version = "1.0.0";
  build = "2275";
  dmg = pkgs.fetchurl {
    url = "https://blob.superlogical.com/public/rex-app/stable-arm64/Rex-${version}-${build}.dmg";
    hash = "sha256-w0t06YzNvrMYlFU08jy0kzDZpFo+xNfl1x9dsSR5q2I=";
  };
  install = pkgs.writeShellApplication {
    name = "rex-install";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./rex/install.sh;
  };
in
{
  home-manager.users.${host.user} =
    { config, ... }:
    let
      inherit (config.home) homeDirectory;
    in
    {
      launchd.agents.rex-app = {
        enable = true;
        config = {
          Label = "com.dotfiles.rex-app";
          ProgramArguments = [
            (lib.getExe install)
            version
            build
            "${dmg}"
          ];
          EnvironmentVariables.PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
          ThrottleInterval = 60;
          ProcessType = "Interactive";
        };
      };

      # The pinned version is the deployed one: no Sparkle checks or installs.
      targets.darwin.defaults."com.superlogical.rex" = {
        SUEnableAutomaticChecks = false;
        SUAutomaticallyUpdate = false;
      };

      # The `rex` CLI lives inside the bundle; put it on the login PATH (~/.local/bin).
      home.file.".local/bin/rex".source =
        config.lib.file.mkOutOfStoreSymlink "${homeDirectory}/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex";
    };
}
