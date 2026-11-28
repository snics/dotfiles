# Application firewall on + stealth mode (decisions log "Firewall (workstation)"). Servers decide
# separately and never set blockAllIncoming (it would block Remote Login on a headless mini).
#
# Signed software (Apple's and Developer-ID apps) may accept connections; everything else asks once
# per binary. Nix-built tools are only ad-hoc signed and change path with every update, so a dev
# server listening beyond localhost (node, python from the store) prompts again after updates.
# Stealth mode ignores ping and probes of closed ports; Remote Login and other sharing services
# keep working.
_: {
  networking.applicationFirewall = {
    enable = true;
    enableStealthMode = true;
    # Explicitly off (the live value): left unset, a Mac that had it on would keep blocking
    # incoming connections to signed apps as well.
    blockAllIncoming = false;
    allowSigned = true;
    allowSignedApp = true;
  };
}
