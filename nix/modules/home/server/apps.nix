# Server switches run over SSH without macOS App Management access.
_: {
  targets.darwin.copyApps.enable = false;
  targets.darwin.linkApps.enable = false;
}
