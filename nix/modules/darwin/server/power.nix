{ lib, host, ... }:
{
  # The lab VM does not expose the Mac mini's power controls.
  config = lib.mkIf (!host.vm) {
    power = {
      restartAfterPowerFailure = true;
      restartAfterFreeze = true;
      sleep = {
        computer = "never";
        harddisk = "never";
        display = 10;
      };
    };

    networking.wakeOnLan.enable = true;

    system.activationScripts.postActivation.text = lib.mkAfter ''
      /usr/bin/pmset -a powernap 0 tcpkeepalive 1
    '';
  };
}
