# git/.gitconfig signs every commit with a GPG key that only exists on the MacBook, so
# agents on a server could not commit at all. The shared config includes ~/.gitconfig.user
# after its [commit] section; switch signing off there, on servers only.
_: {
  home.file.".gitconfig.user".text = ''
    [commit]
      gpgsign = false
  '';
}
