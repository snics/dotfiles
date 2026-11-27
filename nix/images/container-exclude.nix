# Match nixpkgs package names (lib.getName) after importing the shared lists.
[
  # Supplied by the base or incompatible with the image's shell setup.
  "herdr" # The image ships the tmux environment.
  "neovim" # snic/nvim supplies the editor and its prebuilt plugins.
  "zsh" # Debian supplies /bin/zsh for the login shell and tmux config.

  # Restricted packages and the deprecated Gemini CLI.
  "claude-code"
  "gemini-cli"
  "zapp"

  # macOS desktop and virtualization tools.
  "container"
  "dockutil"
  "krunkit"
  "mackup"
  "mas"
  "reattach-to-user-namespace"
  "swift"

  # Host infrastructure, wireless hardware, and heavyweight desktop tools.
  "aircrack-ng"
  "clair"
  "imagemagick"
  "kind"
  "krr"
  "lima"
  "minikube"
  "qemu"
]
