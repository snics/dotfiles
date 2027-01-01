{ lib, host, ... }:
{
  # Sleep timers apply everywhere (the lab VM honours them too, so they are tested there).
  power.sleep = {
    computer = "never";
    harddisk = "never";
    display = 10;
  };

  # These need real hardware: nix-darwin's pre-check exits 2 where restart-after-power-
  # failure is unsupported, and VMs have no Wake-on-LAN.
  power.restartAfterPowerFailure = lib.mkIf (!host.vm) true;
  power.restartAfterFreeze = lib.mkIf (!host.vm) true;
  networking.wakeOnLan.enable = lib.mkIf (!host.vm) true;

  # nix-darwin has no options for these. Only set keys this Mac supports, and never let a
  # refused pmset abort the rest of the activation (it runs under `set -e`).
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if /usr/bin/pmset -g cap 2>/dev/null | /usr/bin/grep -qw powernap; then
      /usr/bin/pmset -a powernap 0 || echo "WARNING: pmset -a powernap 0 failed" >&2
    fi
    if /usr/bin/pmset -g cap 2>/dev/null | /usr/bin/grep -qw tcpkeepalive; then
      /usr/bin/pmset -a tcpkeepalive 1 || echo "WARNING: pmset -a tcpkeepalive 1 failed" >&2
    fi
  '';
}
