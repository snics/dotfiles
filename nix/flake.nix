{
  description = "nico's dotfiles";

  inputs = {
    nixpkgs.url      = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url   = "github:nix-darwin/nix-darwin/master";
    home-manager.url = "github:nix-community/home-manager";

    nix-darwin.inputs.nixpkgs.follows   = "nixpkgs";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = inputs: {
    darwinConfigurations = {
      pikachu = import ./lib/mkDarwin.nix inputs {
        hostname   = "pikachu";
        username   = "nico";
        userModule = ./users/nico.nix;
      };
      vm-test = import ./lib/mkDarwin.nix inputs {
        hostname   = "vm-test";
        username   = "admin";
        userModule = ./users/nico.nix;
      };
    };

    formatter.aarch64-darwin =
      inputs.nixpkgs.legacyPackages.aarch64-darwin.nixfmt-rfc-style;
  };
}
