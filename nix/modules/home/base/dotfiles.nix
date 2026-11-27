{
  config,
  lib,
  host,
  ...
}:
{
  options.my.dotfiles.links = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    description = "Paths relative to the home directory mapped to paths relative to the dotfiles checkout.";
  };

  # Workstations still link their configs with GNU Stow; taking them over is part of the
  # Stow → Home Manager migration (Spec 3, needs `stow -D` first). Until then only
  # servers let Home Manager create the links.
  options.my.dotfiles.manageLinks = lib.mkOption {
    type = lib.types.bool;
    default = host.role == "server";
    description = "Whether Home Manager creates the my.dotfiles.links symlinks on this host.";
  };

  config = {
    # Fold package-owned config directories as Stow does. Keep shared and
    # generated directories (.config, .local/bin, .config/zim) writable.
    my.dotfiles.links = lib.mapAttrs (_: lib.mkDefault) {
      ".zshrc" = "zsh/.zshrc";
      ".zprofile" = "zsh/.zprofile";
      ".zshenv" = "zsh/.zshenv";
      ".config/atuin" = "zsh/.config/atuin";
      ".config/bat" = "zsh/.config/bat";
      ".config/btop" = "zsh/.config/btop";
      ".config/fzf" = "zsh/.config/fzf";
      ".config/starship.toml" = "zsh/.config/starship.toml";
      ".config/yazi" = "zsh/.config/yazi";
      ".config/zim/.zimrc" = "zsh/.config/zim/.zimrc";
      ".config/zim-modules" = "zsh/.config/zim-modules";
      ".local/bin/fzf-preview" = "zsh/.local/bin/fzf-preview";
      ".local/bin/tuicr-branch" = "zsh/.local/bin/tuicr-branch";
      ".local/bin/wt-issue" = "zsh/.local/bin/wt-issue";
      ".local/bin/wt-publish" = "zsh/.local/bin/wt-publish";

      ".gitconfig" = "git/.gitconfig";
      ".config/git" = "git/.config/git";
      ".config/nvim" = "nvim/.config/nvim";
      ".config/tmux" = "tmux/.config/tmux";
      ".config/lazygit" = "lazygit/.config/lazygit";
      ".config/k9s" = "k9s/.config/k9s";
      ".config/tuicr" = "tuicr/.config/tuicr";
      ".config/hunk" = "hunk/.config/hunk";
      ".config/worktrunk" = "worktrunk/.config/worktrunk";
      ".config/herdr" = "herdr/.config/herdr";
      ".local/bin/herdr-launch" = "herdr/.local/bin/herdr-launch";
    };

    home.file = lib.mkIf config.my.dotfiles.manageLinks (
      lib.mapAttrs (_: path: {
        source = config.lib.file.mkOutOfStoreSymlink "${config.my.dotfiles.path}/${path}";
      }) config.my.dotfiles.links
    );
  };
}
