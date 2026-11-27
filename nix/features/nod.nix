# Feature: Nod by n8n on Colima (pinned self-host stack, watchdog, backups) — plan Task 4.
# Enabled per host via `features = [ "nod" ]` in nix/hosts/hosts.toml.
{
  config,
  dotlib,
  host,
  lib,
  pkgs,
  ...
}:
let
  nodVersion = "nod-v0.10.1";
  nodRevision = "d40b2663ae28066f51baaecb4fff90b883c70bff";
  nodSource = pkgs.fetchFromGitHub {
    owner = "n8n-io";
    repo = "nod";
    tag = nodVersion;
    hash = "sha256-K69jwkbtjtKA/AHuUHg2ncPNWILG+qR07xyl+scs1sY=";
  };

  hasNodSecret = dotlib.hasSecret host "nod";
  homeConfig = config.home-manager.users.${host.user};
  inherit (homeConfig.home) homeDirectory;
  nodDir = ".local/share/nod";
  composeDir = "${nodDir}/src/deployment/self-host";
  logDir = "${homeDirectory}/Library/Logs";
  scripts = ./nod;

  # The nixpkgs Docker CLI wrapper discovers these plugins even outside a login shell.
  docker = pkgs.docker.override {
    buildxSupport = true;
    composeSupport = true;
  };
  agentPath =
    lib.makeBinPath [
      pkgs.bash
      pkgs.coreutils
      docker
      pkgs.flock
      pkgs.curl
      pkgs.jq
    ]
    + ":/usr/bin:/bin";
  syncPath = lib.makeBinPath [
    pkgs.coreutils
    pkgs.flock
    pkgs.rsync
  ];

  nodAgent = name: schedule: {
    enable = true;
    config = {
      Label = "com.dotfiles.${name}";
      ProgramArguments = [
        (lib.getExe pkgs.bash)
        "${scripts}/${name}.sh"
      ];
      EnvironmentVariables.PATH = agentPath;
      StandardOutPath = "${logDir}/${name}.log";
      StandardErrorPath = "${logDir}/${name}.log";
    }
    // schedule;
  };
in
{
  sops.secrets.nod-env = lib.mkIf hasNodSecret {
    sopsFile = dotlib.secretFile host "nod";
    key = "env";
    owner = host.user;
    mode = "0400";
  };

  home-manager.users.${host.user} = { lib, ... }: {
    home.packages = [ docker ];

    services.colima = {
      enable = true;
      colimaHomeDir = ".colima";
      dockerPackage = docker;
      profiles.default = {
        isActive = true;
        isService = true;
        setDockerHost = true;
        logFile = "${logDir}/colima-default.log";
        settings = {
          vmType = "vz";
          mountType = "virtiofs";
          runtime = "docker";
          cpu = 4;
          memory = 8;
          disk = 120;
          mounts = [
            {
              location = "${homeDirectory}/${composeDir}";
              writable = false;
            }
          ];
          docker = {
            log-driver = "local";
            log-opts = {
              max-size = "10m";
              max-file = "3";
            };
          };
        };
      };
    };

    home.file = lib.mkIf hasNodSecret {
      "${nodDir}/env/.env".source =
        homeConfig.lib.file.mkOutOfStoreSymlink config.sops.secrets.nod-env.path;
      # The upstream Compose file and backup.sh both read the installation's .env.
      "${composeDir}/.env".source =
        homeConfig.lib.file.mkOutOfStoreSymlink "${homeDirectory}/${nodDir}/env/.env";
    };

    # Link colima.yaml first, then put the mount source and log paths in place before launchd.
    home.activation.nodSource = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "linkGeneration" ] ''
      run env PATH=${lib.escapeShellArg syncPath} ${lib.getExe pkgs.bash} ${scripts}/sync-source.sh ${nodSource} ${nodVersion} ${nodRevision}
    '';

    launchd.agents = {
      # A clean stop should stay stopped. Limit restart loops if the VM cannot boot.
      colima-default.config = {
        KeepAlive = lib.mkForce { SuccessfulExit = false; };
        ThrottleInterval = 60;
      };
      nod-up = nodAgent "nod-up" {
        RunAtLoad = true;
        StartInterval = 300;
      };
      nod-backup = nodAgent "nod-backup" {
        StartCalendarInterval = [
          {
            Hour = 3;
            Minute = 30;
          }
        ];
      };
    };
  };
}
