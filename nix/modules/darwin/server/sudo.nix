{ host, ... }:
{
  # Remote deploy invokes this exact system profile path.
  security.sudo.extraConfig = ''
    ${host.user} ALL=(root) NOPASSWD: /run/current-system/sw/bin/darwin-rebuild
  '';
}
