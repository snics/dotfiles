inputs: { hostname, username, userModule }:
  inputs.nix-darwin.lib.darwinSystem {
    specialArgs = { inherit inputs hostname username; };
    modules = [
      ../hosts/${hostname}.nix
      ../modules/darwin/touchid.nix
      ../modules/darwin/system-defaults.nix
      # NOTE: modules/darwin/homebrew.nix is intentionally absent — added by Spec #2.

      inputs.home-manager.darwinModules.home-manager
      {
        home-manager.useGlobalPkgs       = true;
        home-manager.useUserPackages     = true;
        home-manager.backupFileExtension = "backup";
        home-manager.extraSpecialArgs    = { inherit inputs hostname username; };
        home-manager.users.${username}   = import userModule;
      }
    ];
  };
