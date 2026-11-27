# Log rotation for the fleet's own launchd jobs. nix-darwin's `system.newsyslog` is
# master-only, so write a newsyslog.d file directly (works on both channels). macOS
# newsyslog runs it from launchd; missing files are skipped.
#   size 1024 KB, keep 5 bzip2-compressed generations (J), no signal to the writer (N).
{ host, lib, ... }:
let
  userLogs = [
    "agent-browser-install"
    "clauth-daemon"
    "colima-default"
    "fleet-deploy"
    "nod-backup"
    "nod-up"
    "t3-install"
    "t3-tailscale-serve"
  ];
  line = path: owner: "${path}  ${owner}  644  5  1024  *  JN\n";
in
{
  environment.etc."newsyslog.d/dotfiles.conf".text =
    "# logfilename  [owner:group]  mode  count  size  when  flags\n"
    + lib.concatMapStrings (
      name: line "/Users/${host.user}/Library/Logs/${name}.log" "${host.user}:staff"
    ) userLogs
    + line "/var/log/dotfiles-tailscale-prefs.log" "root:wheel";
}
