{
  pkgs,
  pkgsUnstable,
  lib,
}:
let
  cpu = pkgs.stdenv.hostPlatform.parsed.cpu.name;
  releaseCli = pkgs.callPackage ../pkgs/release-cli.nix { };

  # The public Nix cache does not have these BSL-licensed builds.
  hashicorpCli =
    {
      pname,
      version,
      hashes,
    }:
    let
      releaseCpu = if cpu == "aarch64" then "arm64" else "amd64";
    in
    releaseCli {
      inherit pname version hashes;
      url = "https://releases.hashicorp.com/${pname}/${version}/${pname}_${version}_linux_${releaseCpu}.zip";
      license = pkgs.${pname}.meta.license;
      postInstall = ''
        install -Dm644 LICENSE.txt "$out/share/licenses/${pname}/LICENSE.txt"
      '';
    };

  packer = hashicorpCli {
    pname = "packer";
    version = "1.16.2";
    hashes = {
      aarch64-linux = "5d7d6de86a49b2d64f3c0eef5766855b580e10a7c45bd6605ba8f1dead7815ea";
      x86_64-linux = "abbfe0cf74985084112659b53e3565f264f70a20914c3b7c4f789f54f61c2414";
    };
  };

  terraform = hashicorpCli {
    pname = "terraform";
    version = "1.17.2";
    hashes = {
      aarch64-linux = "858e08c181a76b6b223e8c767a8e983922eebe2d062db949a2de66ce040c368c";
      x86_64-linux = "e6f16b2f0b137ee5729caa8c4e79a3bae4ee261acd198a1fcfa8584a6296605b";
    };
  };

  vault = hashicorpCli {
    pname = "vault";
    version = "2.0.3";
    hashes = {
      aarch64-linux = "9423a715aea0689f9e498fe7cc5ea692aa1eff282f8b9bc26af28cad69d6d841";
      x86_64-linux = "1e0ffb7a82491219c7242da6e05e2d756b05d1097c29799a42228661f229bc2a";
    };
  };

  worktrunk =
    let
      version = "0.82.0";
      directory = "worktrunk-${cpu}-unknown-linux-musl";
    in
    releaseCli {
      inherit version;
      pname = "worktrunk";
      executable = "wt";
      binary = "${directory}/wt";
      url = "https://github.com/max-sixty/worktrunk/releases/download/v${version}/${directory}.tar.xz";
      hashes = {
        aarch64-linux = "b907f891bc051dcfc13fa479194e156b356f434a37103522ea1fe1b7ded899b5";
        x86_64-linux = "d1e38cf36d8c14ef0682a6d6617f8a512b1a971feb3dfa437419d00136e19a3e";
      };
      license = with lib.licenses; [
        mit
        asl20
      ];
      postInstall = ''
        install -Dm755 ${directory}/git-wt "$out/bin/git-wt"
        install -Dm644 ${directory}/LICENSE "$out/share/licenses/worktrunk/LICENSE"
      '';
    };

  packageArgs = {
    inherit lib;
    pkgs = pkgs // {
      inherit packer terraform vault;
      coder = pkgs.coder.override { inherit terraform; };

      # The workstation list enables both plugins. The Nix wrapper finds them
      # in their own store paths via DOCKER_CLI_PLUGIN_DIRS.
      docker = pkgs.docker-client;

      bfg-repo-cleaner = pkgs.bfg-repo-cleaner.override { jre = pkgs.jre_headless; };
      dex2jar = pkgs.dex2jar.override { jre = pkgs.jre_headless; };
      ghostscript = pkgs.ghostscript_headless;
      # Keep search, text, archive, PDF, and SVG support without video thumbnails
      # or ImageMagick-backed previews.
      yazi = pkgs.yazi.override {
        optionalDeps = with pkgs; [
          jq
          poppler-utils
          _7zz
          fd
          ripgrep
          fzf
          zoxide
          chafa
          resvg
        ];
      };
    };
    # The uncached 0.82.0 source build exceeded the eval VM's memory.
    pkgsUnstable =
      pkgsUnstable
      // lib.optionalAttrs (lib.getVersion pkgsUnstable.worktrunk == worktrunk.version) {
        inherit worktrunk;
      };
  };

  sharedPackages = lib.concatMap (file: import file packageArgs) [
    ../packages/ai.nix
    ../packages/core-cli.nix
    ../packages/git.nix
    ../packages/security.nix
    ../packages/shell.nix
    ../packages/workstation-cli.nix
    ../packages/workstation-containers.nix
    ../packages/workstation-dev.nix
    ../packages/workstation-k8s.nix
    ../packages/workstation-media.nix
    ../packages/workstation-pentest.nix
    ../packages/workstation-sdks.nix
  ];
  excluded = import ./container-exclude.nix;
in
pkgs.buildEnv {
  name = "devenv-env";
  paths =
    lib.filter (
      pkg: !(lib.elem (lib.getName pkg) excluded) && lib.meta.availableOn pkgs.stdenv.hostPlatform pkg
    ) sharedPackages
    ++ (with pkgs; [
      direnv # Enabled by a Home Manager module on workstations.
      freetds # Keg-only on workstations.
      krb5 # Keg-only on workstations.
      ucspi-tcp # Nixpkgs only supports Linux.
      glibcLocalesUtf8
      cacert
    ]);
  pathsToLink = [
    "/bin"
    "/sbin"
    "/etc/ssl/certs"
    "/lib/locale"
    "/share/zsh"
  ];
}
