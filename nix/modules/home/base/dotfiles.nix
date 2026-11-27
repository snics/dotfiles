{
  config,
  lib,
  host,
  ...
}:
let
  # Every ancestor directory of a link target (".config/herdr/plugins/config" →
  # ".config", ".config/herdr", ".config/herdr/plugins").
  ancestors =
    target:
    let
      parts = lib.splitString "/" target;
    in
    map (n: lib.concatStringsSep "/" (lib.take n parts)) (lib.range 1 (lib.length parts - 1));
  linkParents = lib.unique (lib.concatMap ancestors (lib.attrNames config.my.dotfiles.links));
in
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
      # btop, k9s, lazygit and herdr write runtime state next to their config, so (like
      # Stow on the MacBook) their directories stay real and only the files are linked.
      ".config/btop/btop.conf" = "zsh/.config/btop/btop.conf";
      ".config/btop/themes" = "zsh/.config/btop/themes";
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
      ".config/lazygit/config.yml" = "lazygit/.config/lazygit/config.yml";
      ".config/k9s/aliases.yaml" = "k9s/.config/k9s/aliases.yaml";
      ".config/k9s/config.yaml" = "k9s/.config/k9s/config.yaml";
      ".config/k9s/jumps.yaml" = "k9s/.config/k9s/jumps.yaml";
      ".config/k9s/plugins.yaml" = "k9s/.config/k9s/plugins.yaml";
      ".config/k9s/skins" = "k9s/.config/k9s/skins";
      ".config/tuicr" = "tuicr/.config/tuicr";
      ".config/hunk" = "hunk/.config/hunk";
      ".config/worktrunk" = "worktrunk/.config/worktrunk";
      ".config/herdr/config.toml" = "herdr/.config/herdr/config.toml";
      ".config/herdr/plugins.list" = "herdr/.config/herdr/plugins.list";
      ".config/herdr/plugins.lock" = "herdr/.config/herdr/plugins.lock";
      ".config/herdr/plugins/config" = "herdr/.config/herdr/plugins/config";
      ".local/bin/herdr-launch" = "herdr/.local/bin/herdr-launch";
    };

    home.file = lib.mkIf config.my.dotfiles.manageLinks (
      lib.mapAttrs (_: path: {
        source = config.lib.file.mkOutOfStoreSymlink "${config.my.dotfiles.path}/${path}";
      }) config.my.dotfiles.links
    );

    # Turning a whole-directory link into per-file links (e.g. .config/herdr) leaves the old
    # directory symlink in place: Home Manager's orphan cleanup keeps it because the path
    # still exists (as a directory) in the new generation, and the new file links are then
    # "skipped since they are the same". Drop such stale links before the link check. Only
    # symlinks into a home-manager-files store path are touched, never real directories.
    home.activation.dropStaleDirectoryLinks = lib.mkIf config.my.dotfiles.manageLinks (
      lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
        for dir in ${lib.escapeShellArgs linkParents}; do
          target="$HOME/$dir"
          if [[ -L "$target" ]] && [[ "$(readlink "$target")" == /nix/store/*-home-manager-files/* ]]; then
            run rm "$target"
          fi
        done
      ''
    );
  };
}
