# sudo via Touch ID or Apple Watch, also inside Rex and tmux (pam_reattach).
_: {
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    watchIdAuth = true;
    reattach = true;
  };

  # _macOS/touchid-sudo.sh wrote this file before nix-darwin owned it; with its hash
  # known, the first switch moves it to *.before-nix-darwin instead of aborting.
  environment.etc."pam.d/sudo_local".knownSha256Hashes = [
    "c0c29780526c43764f051a0d24d519fdcf1a1384544e2a8e8f697320656d6fea"
  ];
}
