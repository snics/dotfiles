{ config, ... }: {
  # Empty buffer. Spec #3 populates this with entries like:
  #   xdg.configFile."nvim".source =
  #     config.lib.file.mkOutOfStoreSymlink
  #       "${config.home.homeDirectory}/.dotfiles/nvim/.config/nvim";
}
