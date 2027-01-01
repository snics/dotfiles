# sops-nix: secrets live in nix/secrets/<host>/<group>.yaml and are decrypted with the
# host's SSH host key (age). Features declare their own `sops.secrets` only when
# `dotlib.hasSecret host "<group>"` is true; nothing is configured for hosts without secrets.
{ lib, host, ... }:
{
  config = lib.mkIf (builtins.pathExists (../../../secrets + "/${host.name}")) {
    sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  };
}
