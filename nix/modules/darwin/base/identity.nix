# Names, revision and locale facts that come from the host registry.
{
  lib,
  host,
  self,
  ...
}:
{
  networking = {
    hostName = host.name;
    localHostName = host.name;
    inherit (host) computerName;
  };
  system.defaults.smb.NetBIOSName = lib.toUpper (lib.substring 0 15 host.name);

  # `darwin-version --configuration-revision` shows which commit a host runs.
  system.configurationRevision = self.rev or self.dirtyRev or null;

  time.timeZone = "Europe/Berlin";

  # NVRAM is not writable in Tart VMs.
  system.startup.chime = lib.mkIf (!host.vm) false;
}
