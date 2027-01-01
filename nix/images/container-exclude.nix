# Match nixpkgs package names (lib.getName) after importing the shared lists.
[
  # Supplied by the base or incompatible with the image's shell setup.
  "neovim" # snic/nvim supplies the editor and its prebuilt plugins.
  "zsh" # Debian supplies /bin/zsh for the login shell.

  # Not redistributable in a public image.
  "antigravity-cli"
  "claude-code"
  "zapp"

  # macOS desktop and virtualization tools.
  "container"
  "dockutil"
  "krunkit"
  "mas"

  # Host infrastructure, wireless hardware, and heavyweight desktop tools.
  "ffmpeg"
  "google-cloud-sdk"
  "imagemagick"
  "kind"
  "krr"
  "lima"
  "minikube"
  "qemu"
]
