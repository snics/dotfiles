# Fleet library: validates the host registry and builds one darwinConfiguration per host.
{ inputs, self }:
let
  inherit (inputs.nixpkgs) lib;
  dotlib = import ./dotlib.nix { inherit lib; };

  roles = [
    "server"
    "workstation"
  ];
  nameRegex = "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?";
  knownKeys = [
    "role"
    "user"
    "computerName"
    "features"
    "sshHost"
    "channel"
    "vm"
    "age"
    "tailscaleRoutes"
    "loginwindowText"
    "dotfilesPath"
    "system"
  ];

  # Servers follow the stable release, workstations follow unstable (see the design doc §3).
  channels = {
    stable = {
      nixpkgs = inputs.nixpkgs-stable;
      nix-darwin = inputs.nix-darwin-stable;
      home-manager = inputs.home-manager-stable;
    };
    unstable = {
      nixpkgs = inputs.nixpkgs;
      nix-darwin = inputs.nix-darwin;
      home-manager = inputs.home-manager;
    };
  };

  registry = builtins.fromTOML (builtins.readFile ../hosts/hosts.toml);

  require = cond: msg: cond || throw "nix/hosts/hosts.toml: ${msg}";

  normalize =
    name: h:
    let
      role = h.role or (throw "nix/hosts/hosts.toml: [${name}] needs `role`");
      user = h.user or (throw "nix/hosts/hosts.toml: [${name}] needs `user`");
      features = h.features or [ ];
      channel = h.channel or (if role == "server" then "stable" else "unstable");
      unknown = lib.subtractLists knownKeys (lib.attrNames h);
      featureExists = f: builtins.pathExists (../features + "/${f}.nix");
    in
    assert require (
      builtins.match nameRegex name != null
    ) "host name '${name}' must match ^${nameRegex}$";
    assert require (builtins.elem role roles)
      "[${name}] role '${role}' must be one of: ${toString roles}";
    assert require (builtins.hasAttr channel channels)
      "[${name}] channel '${channel}' must be stable or unstable";
    assert require (unknown == [ ]) "[${name}] unknown key(s): ${toString unknown}";
    assert lib.all (
      f: require (featureExists f) "[${name}] unknown feature '${f}' (no nix/features/${f}.nix)"
    ) features;
    {
      inherit
        name
        role
        user
        features
        channel
        ;
      system = h.system or "aarch64-darwin";
      computerName = h.computerName or name;
      sshHost = h.sshHost or name;
      vm = h.vm or false;
      age = h.age or null;
      tailscaleRoutes = h.tailscaleRoutes or [ ];
      loginwindowText = h.loginwindowText or null;
      dotfilesPath = h.dotfilesPath or "/Users/${user}/.dotfiles";
    };

  hosts = lib.mapAttrs normalize registry;

  mkDarwin = import ./mkDarwin.nix {
    inherit
      inputs
      self
      lib
      dotlib
      channels
      ;
  };
in
{
  inherit hosts dotlib;
  darwinConfigurations = lib.mapAttrs (_: mkDarwin) hosts;
}
