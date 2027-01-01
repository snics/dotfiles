# Feature: Nod by n8n on Colima (pinned self-host stack, watchdog, backups) — plan Task 4.
# Enabled per host via `features = [ "nod" ]` in nix/hosts/hosts.toml.
{
  config,
  dotlib,
  host,
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
let
  nodVersion = "nod-v0.11.4";
  nodRevision = "06ac45b156f514ab4f60ff5d8f19924de22c90ce";
  nodSource = pkgs.fetchFromGitHub {
    owner = "n8n-io";
    repo = "nod";
    tag = nodVersion;
    hash = "sha256-SmyT1B5EJ82gzJgwb2278cHQi9yKcVhQDwBPoNjYevg=";
  };

  hasNodSecret = dotlib.hasSecret host "nod";
  homeConfig = config.home-manager.users.${host.user};
  inherit (homeConfig.home) homeDirectory;
  nodDir = ".local/share/nod";
  composeDir = "${nodDir}/src/deployment/self-host";
  logDir = "${homeDirectory}/Library/Logs";
  backupWatch = "${homeDirectory}/${nodDir}/backup-watch-since";
  deployedMarker = "${homeDirectory}/${nodDir}/build-version";
  scripts = ./nod;

  backupStatus = pkgs.writeShellApplication {
    name = "nod-backup-status";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      exec ${lib.getExe pkgs.bash} "${scripts}/nod-backup-status.sh" "$@"
    '';
  };

  colima = pkgsUnstable.colima;
  # The nixpkgs Docker CLI wrapper discovers these plugins even outside a login shell.
  docker = pkgs.docker.override {
    buildxSupport = true;
    composeSupport = true;
  };
  agentPath =
    lib.makeBinPath [
      pkgs.bash
      pkgs.coreutils
      colima
      # Use the same Lima as Colima's wrapper when the guest will not shut down.
      pkgsUnstable.lima-full
      docker
      pkgs.flock
      pkgs.curl
      pkgs.jq
      pkgs.rsync
    ]
    + ":/run/current-system/sw/bin:/usr/sbin:/usr/bin:/bin";

  nodAgent = name: args: schedule: {
    enable = true;
    config = {
      Label = "com.dotfiles.${name}";
      ProgramArguments = [
        (lib.getExe pkgs.bash)
        "${scripts}/${name}.sh"
      ]
      ++ args;
      EnvironmentVariables.PATH = agentPath;
      StandardOutPath = "${logDir}/${name}.log";
      StandardErrorPath = "${logDir}/${name}.log";
    }
    // schedule;
  };
in
{
  environment.systemPackages = [ backupStatus ];
  programs.zsh.interactiveShellInit = ''
    if [[ -o login && -n "''${SSH_TTY:-}" && "$USER" == ${lib.escapeShellArg host.user} ]]; then
      ${lib.getExe backupStatus} --warn-only || true
    fi
  '';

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
      # The validated 0.10.3 package wraps its matching Lima from the same package set.
      package = colima;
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
    home.activation.nodDirectories =
      lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "linkGeneration" ]
        ''
          (
            umask 077
            run mkdir -p ${
              lib.escapeShellArgs [
                "${homeDirectory}/${composeDir}"
                logDir
              ]
            }
            run touch ${
              lib.escapeShellArgs (
                map (name: "${logDir}/${name}.log") [
                  "colima-default"
                  "nod-up"
                  "nod-backup"
                ]
              )
            }
            ${lib.optionalString hasNodSecret ''
              if [[ ! -e ${lib.escapeShellArg backupWatch} && ! -s ${lib.escapeShellArg deployedMarker} ]]; then
                run touch ${lib.escapeShellArg backupWatch}
              fi
            ''}
          )
        '';

    launchd.agents = {
      # Limit launchd retries if the VM cannot boot. The Nod watchdog also handles a failed VM
      # while Colima's foreground process is still running.
      colima-default.config = {
        KeepAlive = lib.mkForce { SuccessfulExit = false; };
        ThrottleInterval = 60;
        # Home Manager reloads changed plists. Colima stops the VM on SIGTERM.
        EnvironmentVariables.COLIMA_SETTINGS_HASH = builtins.hashString "sha256" (
          builtins.toJSON homeConfig.services.colima.profiles.default.settings
        );
      };
      nod-up =
        nodAgent "nod-up"
          [
            "${nodSource}"
            nodVersion
            nodRevision
            homeConfig.launchd.agents.colima-default.config.Label
          ]
          {
            RunAtLoad = true;
            StartInterval = 300;
          };
      nod-backup = nodAgent "nod-backup" [ ] {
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
