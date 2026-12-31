# Build one darwinSystem from a normalised registry entry (see lib/default.nix).
#
# Module order: home-manager + sops-nix → options → base role → host role →
# features (per host, from hosts.toml) → hosts/<name>.nix (optional overrides).
{
  inputs,
  self,
  lib,
  dotlib,
  channels,
}:
host:
let
  ch = channels.${host.channel};
  unfree = import ./unfree.nix;
  allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) unfree;
  overlay = import ../pkgs;

  # Packages that do not build on unstable right now, taken from the stable channel instead.
  # thc-hydra: its samba 4.25.4 fails on macOS (NixOS/nixpkgs#608367).
  stableFallbacks = _final: _prev: {
    inherit (inputs.nixpkgs-stable.legacyPackages.${host.system}) thc-hydra;
  };

  # Fast-moving tools (AI CLIs, agent-browser) come from unstable even on stable servers.
  pkgsUnstable = import inputs.nixpkgs {
    inherit (host) system;
    overlays = [ overlay ];
    config = { inherit allowUnfreePredicate; };
  };

  specialArgs = {
    inherit
      inputs
      self
      host
      pkgsUnstable
      dotlib
      ;
  };

  hostFile = ../hosts + "/${host.name}.nix";
in
ch.nix-darwin.lib.darwinSystem {
  inherit specialArgs;
  modules = [
    ch.home-manager.darwinModules.home-manager
    inputs.sops-nix.darwinModules.sops
  ]
  ++ lib.optional (host.role == "workstation") inputs.nix-homebrew.darwinModules.nix-homebrew
  ++ [
    ../modules/darwin/options.nix
    ../roles/base.nix
    (../roles + "/${host.role}.nix")
    {
      nixpkgs.hostPlatform = host.system;
      nixpkgs.overlays = [
        overlay
        stableFallbacks
      ];
      nixpkgs.config = { inherit allowUnfreePredicate; };
      home-manager.extraSpecialArgs = specialArgs;
    }
  ]
  ++ map (f: ../features + "/${f}.nix") host.features
  ++ lib.optional (builtins.pathExists hostFile) hostFile;
}
