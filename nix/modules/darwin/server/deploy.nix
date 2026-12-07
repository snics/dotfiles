# Passwordless remote deploys without handing root to whatever else runs as the admin user
# (T3 Code agents, bots). sudo allows exactly one command, `fleet-apply <commit>`, and
# fleet-apply only switches to a commit that
#   1. is on a branch of the fleet's GitHub repository (fetched into a root-owned clone), and
#   2. is signed by a key in nix/keys/gpg/deploy-signers.asc (the MacBook's commit-signing key),
# building it from that exact revision. An agent can neither edit the root-owned clone nor
# sign commits, so it cannot get a configuration of its choice applied as root.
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
  checkout = "/var/lib/fleet/dotfiles";

  fleetApply = pkgs.writeShellApplication {
    name = "fleet-apply";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.flock
      pkgs.git
      # Default (binary-cached) gnupg: fleet-apply only verifies signatures, no pinentry.
      pkgs.gnupg
    ];
    text = ''
      # sudo keeps the caller's HOME on macOS. Root git must never read the admin user's
      # (user-writable) git config — a hook, core.hooksPath or core.fsmonitor there would
      # run as root.
      export HOME=/var/root GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
      unset XDG_CONFIG_HOME GIT_DIR GIT_WORK_TREE GIT_CONFIG_PARAMETERS

      rev=''${1:-}
      if [[ ! "$rev" =~ ^[0-9a-f]{40}$ ]]; then
        echo "usage: sudo fleet-apply <40-character commit sha>" >&2
        exit 2
      fi
      if [[ $EUID -ne 0 ]]; then
        echo "fleet-apply: run it with sudo" >&2
        exit 2
      fi
      umask 022

      # One deploy at a time: a retried deploy must not race a switch that is still running.
      # The lock stays held by darwin-rebuild after the final exec.
      # Root only: flock works on a read-only descriptor, so a readable lock could be held by anyone.
      exec 9>/var/run/fleet-apply.lock
      chmod 600 /var/run/fleet-apply.lock
      if ! flock -n 9; then
        echo "fleet-apply: another deploy is still running on this host" >&2
        exit 75
      fi

      if [[ ! -d ${checkout}/.git ]]; then
        mkdir -p "$(dirname ${checkout})"
        git clone --quiet --no-checkout ${lib.escapeShellArg cfg.repo} ${checkout}
      fi
      git -C ${checkout} remote set-url origin ${lib.escapeShellArg cfg.repo}
      git -C ${checkout} fetch --quiet --prune origin

      if [[ -z "$(git -C ${checkout} branch --remotes --contains "$rev" 2>/dev/null)" ]]; then
        echo "fleet-apply: $rev is not on any branch of ${cfg.repo} — push it first" >&2
        exit 1
      fi

      # Verify the signature against a throwaway keyring that holds only the deploy signers.
      GNUPGHOME=$(mktemp -d)
      export GNUPGHOME
      trap 'rm -rf "$GNUPGHOME"' EXIT
      gpg --quiet --batch --import ${cfg.signers} 2>/dev/null

      # An expired signer refuses every deploy, including the one that would ship its
      # extension (then only a password `sudo darwin-rebuild switch` on the host helps).
      soon=$(($(date +%s) + 60 * 86400))
      while IFS=: read -r type _ _ _ keyid _ expires _; do
        if [[ $type == pub && -n $expires && $expires -lt $soon ]]; then
          echo "WARNING: deploy signer $keyid expires on $(date -d "@$expires" +%F). Extend it" \
            "(gpg --quick-set-expire), re-export it into nix/keys/gpg/deploy-signers.asc and deploy before then." >&2
        fi
      done < <(gpg --batch --with-colons --list-keys 2>/dev/null)

      status=$(git -C ${checkout} -c gpg.program=gpg log -1 --format=%G? "$rev")
      case "$status" in
        G | U) ;;
        *)
          echo "fleet-apply: $rev is not signed by a deploy signer (git %G? = $status) — refusing" >&2
          exit 1
          ;;
      esac

      git -C ${checkout} -c advice.detachedHead=false checkout --quiet --force --detach "$rev"
      # exec replaces the shell, so the EXIT trap would never clean the keyring up.
      rm -rf "$GNUPGHOME"
      trap - EXIT
      echo "==> fleet-apply: switching ${host.name} to $rev"
      exec /run/current-system/sw/bin/darwin-rebuild switch \
        --flake "git+file://${checkout}?dir=nix&rev=$rev#${host.name}"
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
