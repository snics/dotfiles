{
  config,
  lib,
  pkgs,
  host,
  ...
}:
let
  cfg = config.my.dotfiles;
  isWorkstation = host.role == "workstation";

  # Stow mirrors paths: `<pkg>/<path>` in the checkout is linked at `~/<path>`.
  mirror = pkg: paths: lib.genAttrs paths (path: "${pkg}/${path}");

  # Every ancestor directory of a link target (".config/herdr/plugins/config" →
  # ".config", ".config/herdr", ".config/herdr/plugins").
  ancestors =
    target:
    let
      parts = lib.splitString "/" target;
    in
    map (n: lib.concatStringsSep "/" (lib.take n parts)) (lib.range 1 (lib.length parts - 1));
  linkParents = lib.unique (lib.concatMap ancestors (lib.attrNames cfg.links));

  # Every path Home Manager links into $HOME (any module's home.file) and the directories above.
  hmTargets = lib.mapAttrsToList (_: file: file.target) (
    lib.filterAttrs (_: file: file.enable) config.home.file
  );
  hmPaths = lib.unique (lib.concatMap (target: ancestors target ++ [ target ]) hmTargets);

  # The read-only check before anything of an activation writes (dotfiles-guard.sh: Stow links on
  # Home Manager's paths, or manageLinks = false over Home Manager's dotfile links). `guard <home>`.
  guard = pkgs.writeShellScript "dotfiles-guard" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:$PATH
    exec ${pkgs.bash}/bin/bash ${./dotfiles-guard.sh} "$1" ${lib.escapeShellArg cfg.path} ${lib.boolToString cfg.manageLinks} \
      ${pkgs.writeText "hm-paths" (lib.concatLines hmPaths)} \
      ${pkgs.writeText "dotfile-targets" (lib.concatLines (lib.attrNames cfg.links))}
  '';

  # Fold package-owned config directories as Stow does. Keep shared and
  # generated directories (.config, .local/bin, .config/zim) writable.
  shared = {
    ".zshrc" = "zsh/.zshrc";
    ".zprofile" = "zsh/.zprofile";
    ".zshenv" = "zsh/.zshenv";
    ".config/atuin" = "zsh/.config/atuin";
    ".config/bat" = "zsh/.config/bat";
    # btop, k9s, lazygit and herdr write runtime state next to their config, so (like
    # Stow on the MacBook) their directories stay real and only the files are linked.
    ".config/btop/btop.conf" = "zsh/.config/btop/btop.conf";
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
    ".config/tuicr" = "tuicr/.config/tuicr";
    ".config/hunk" = "hunk/.config/hunk";
    ".config/worktrunk" = "worktrunk/.config/worktrunk";
    ".config/herdr/config.toml" = "herdr/.config/herdr/config.toml";
    ".config/herdr/plugins.list" = "herdr/.config/herdr/plugins.list";
    ".config/herdr/plugins.lock" = "herdr/.config/herdr/plugins.lock";
    ".local/bin/herdr-launch" = "herdr/.local/bin/herdr-launch";
  };

  # A server starts from an empty home directory, so these directories are linked whole.
  server = {
    ".config/btop/themes" = "zsh/.config/btop/themes";
    ".config/k9s/skins" = "k9s/.config/k9s/skins";
    ".config/herdr/plugins/config" = "herdr/.config/herdr/plugins/config";
  };

  # Workstations get exactly the links GNU Stow made on pikachu, so the cutover
  # (`just stow-to-hm`, _docs/workstation-cutover.md) swaps them one for one and backs up
  # nothing. btop, k9s and herdr had created these directories before Stow ran, so Stow
  # linked the files inside them; herdr also keeps every other plugin's state in
  # plugins/config. The packages' .stow-local-ignore files keep Stow to this table (zsh
  # ignores only its own top-level themes/, zed its README).
  workstation =
    mirror "zsh" (
      map (flavor: ".config/btop/themes/catppuccin_${flavor}.theme") [
        "frappe"
        "latte"
        "macchiato"
        "mocha"
      ]
    )
    // mirror "k9s" [
      ".config/k9s/skins/catppuccin-mocha.yaml"
      ".config/k9s/skins/catppuccin-mocha-transparent.yaml"
    ]
    // mirror "herdr" (
      map (file: ".config/herdr/plugins/config/${file}") [
        "cloudmanic.herdr-plus/config.toml"
        "cloudmanic.herdr-plus/projects/dotfiles.toml"
        "cloudmanic.herdr-plus/quick-actions/spawn-agent.toml"
        "jhochenbaum.hunkdiff/config.toml"
        "persiyanov.reviewr/config.toml"
        "sessionizer/config.toml"
        "worktrunk/config.toml"
      ]
    )
    # GUI apps. Ghostty only reads its config: the directory is linked whole.
    // mirror "ghostty" [ ".config/ghostty" ]
    # Zed rewrites settings.json and keeps its own state next to it: only the files are
    # linked, out of the store, so its writes land in the checkout as with Stow.
    // mirror "zed" [
      ".config/zed/keymap.json"
      ".config/zed/settings.json"
      ".config/zed/snippets"
      ".config/zed/tasks.json"
    ]
    // mirror "cursor" [
      ".cursor/cli-config.json"
      ".cursor/mcp.json"
      "Library/Application Support/Cursor/User/keybindings.json"
      "Library/Application Support/Cursor/User/settings.json"
    ];
in
{
  options.my.dotfiles.links = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    description = "Paths relative to the home directory mapped to paths relative to the dotfiles checkout.";
  };

  # Workstations link their configs with GNU Stow until the cutover: `just stow-to-hm`
  # unstows the packages, sets this to true in nix/hosts/<host>.nix and switches (the host's
  # first switch must leave Stow's links alone). Servers let Home Manager create the links.
  options.my.dotfiles.manageLinks = lib.mkOption {
    type = lib.types.bool;
    default = host.role == "server";
    description = "Whether Home Manager creates the my.dotfiles.links symlinks on this host.";
  };

  # Workstations run it first in nix-darwin's preActivation (modules/darwin/workstation) and in
  # Home Manager's activation below; nothing references it on servers.
  options.my.dotfiles.guard = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    internal = true;
    description = "Read-only pre-activation check of the dotfile links: `guard <home>` exits 1 to refuse.";
  };

  config = {
    my.dotfiles.links = lib.mapAttrs (_: lib.mkDefault) (
      shared // (if isWorkstation then workstation else server)
    );

    home.file = lib.mkIf cfg.manageLinks (
      lib.mapAttrs (_: path: {
        source = config.lib.file.mkOutOfStoreSymlink "${cfg.path}/${path}";
      }) cfg.links
    );

    # Turning a whole-directory link into per-file links (e.g. .config/herdr) leaves the old
    # directory symlink in place: Home Manager's orphan cleanup keeps it because the path
    # still exists (as a directory) in the new generation, and the new file links are then
    # "skipped since they are the same". Drop such stale links before the link check. Only
    # symlinks into a home-manager-files store path are touched, never real directories.
    home.activation.dropStaleDirectoryLinks = lib.mkIf cfg.manageLinks (
      lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
        for dir in ${lib.escapeShellArgs linkParents}; do
          target="$HOME/$dir"
          if [[ -L "$target" ]] && [[ "$(readlink "$target")" == /nix/store/*-home-manager-files/* ]]; then
            run rm "$target"
          fi
        done
      ''
    );

    my.dotfiles.guard = guard;

    # Workstations still have GNU Stow links into the checkout until the cutover. Home Manager
    # must never meet one: it fails on a linked directory, and below a Stow-folded directory
    # it writes its links into the checkout and backs up the repo's own files. This holds for
    # any module's home.file, before and after the cutover. After the cutover, a generation
    # without the links (a stale checkout, darwin-rebuild --rollback) must not delete them.
    # First of all entries — before dropStaleDirectoryLinks, the first one that writes.
    home.activation.dotfilesGuard = lib.mkIf isWorkstation (
      lib.hm.dag.entryBefore
        [
          "checkFilesChanged"
          "dropStaleDirectoryLinks"
          "checkLinkTargets"
          "writeBoundary"
        ]
        ''
          ${guard} "$HOME"
        ''
    );
  };
}
