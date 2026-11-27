{
  description = "nico's dotfiles — nix-darwin + home-manager fleet (see nix/AGENTS.md)";

  inputs = {
    # Workstations follow unstable.
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Servers follow the stable release. Bump all three together to 26.11 once
    # nixpkgs-26.11-darwin, nix-darwin-26.11 and release-26.11 exist.
    nixpkgs-stable.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
    nix-darwin-stable = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };
    home-manager-stable = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-homebrew.url = "github:zhaofengli/nix-homebrew";
    homebrew-core = {
      url = "github:Homebrew/homebrew-core";
      flake = false;
    };
    homebrew-cask = {
      url = "github:Homebrew/homebrew-cask";
      flake = false;
    };
    homebrew-webfonttools = {
      url = "github:bramstein/homebrew-webfonttools";
      flake = false;
    };
    homebrew-herdrctx = {
      url = "github:j0urneyk/homebrew-tap";
      flake = false;
    };
    homebrew-holmesgpt = {
      url = "github:robusta-dev/homebrew-holmesgpt";
      flake = false;
    };
  };

  outputs =
    inputs@{ self, nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;
      fleet = import ./lib { inherit inputs self; };
      forAllSystems = lib.genAttrs [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      darwinHosts = lib.filterAttrs (_: h: h.system == "aarch64-darwin") fleet.hosts;
    in
    {
      inherit (fleet) darwinConfigurations;

      # Normalised registry for scripts: `nix eval --json ./nix#lib.hosts`
      lib = { inherit (fleet) hosts; };

      # `nix flake check` instantiates (and on a Mac builds) every darwin host.
      checks.aarch64-darwin = lib.mapAttrs (
        name: _: fleet.darwinConfigurations.${name}.system
      ) darwinHosts;

      packages =
        # Toolset of the snic/devenv Docker image (_images/devenv/Dockerfile).
        lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (
          system:
          let
            unfree = import ./lib/unfree.nix;
            pkgs = import nixpkgs {
              inherit system;
              overlays = [ (import ./pkgs) ];
              config = {
                allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) unfree;
                # Archived upstream; kept so the image still ships `mc` (see _images/README.md).
                permittedInsecurePackages = [ "minio-client-2025-08-13T08-35-41Z" ];
              };
            };
          in
          {
            devenv-env = import ./images/devenv-env.nix {
              inherit pkgs lib;
              pkgsUnstable = pkgs;
            };
          }
        )
        // {
          # Pinned bootstrap tool per channel for the first switch on a fresh Mac.
          aarch64-darwin = {
            darwin-rebuild = inputs.nix-darwin.packages.aarch64-darwin.darwin-rebuild;
            darwin-rebuild-stable = inputs.nix-darwin-stable.packages.aarch64-darwin.darwin-rebuild;
          };
        };

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}
