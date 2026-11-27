{
  pkgs,
  pkgsUnstable,
  lib,
}:
let
  packageArgs = {
    inherit pkgs lib;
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
    ../packages/dev.nix
    ../packages/git.nix
    ../packages/security.nix
    ../packages/shell.nix
  ];
  excluded = import ./container-exclude.nix;

  inherit (pkgs.stdenv.hostPlatform) system;
  cpu = pkgs.stdenv.hostPlatform.parsed.cpu.name;

  # Pinned upstream archives for tools without a usable cached Linux build.
  releaseCli =
    {
      pname,
      version,
      url,
      hashes,
      license,
      executable ? pname,
      binary ? executable,
      postInstall,
    }:
    pkgs.stdenvNoCC.mkDerivation {
      inherit pname version postInstall;
      src = pkgs.fetchurl {
        inherit url;
        sha256 = hashes.${system};
      };
      sourceRoot = ".";
      nativeBuildInputs = [ pkgs.autoPatchelfHook ] ++ lib.optional (lib.hasSuffix ".zip" url) pkgs.unzip;
      buildInputs = [ pkgs.stdenv.cc.cc.lib ];
      installPhase = ''
        runHook preInstall
        install -Dm755 ${lib.escapeShellArg binary} "$out/bin/${executable}"
        runHook postInstall
      '';
      meta = {
        inherit license;
        platforms = builtins.attrNames hashes;
      };
    };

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

  coder = pkgs.coder.override { inherit terraform; };

  vault = hashicorpCli {
    pname = "vault";
    version = "2.0.3";
    hashes = {
      aarch64-linux = "9423a715aea0689f9e498fe7cc5ea692aa1eff282f8b9bc26af28cad69d6d841";
      x86_64-linux = "1e0ffb7a82491219c7242da6e05e2d756b05d1097c29799a42228661f229bc2a";
    };
  };

  pkgx =
    let
      version = "2.11.1";
      releaseCpu = lib.replaceStrings [ "_" ] [ "-" ] cpu;
      licenseFile = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/pkgxdev/pkgx/v${version}/LICENSE.txt";
        sha256 = "f9e73cf0b1182acbe4d2c623f9970c131c0be0d955bb0609cd98551eabf9f118";
      };
    in
    releaseCli {
      inherit version;
      pname = "pkgx";
      url = "https://github.com/pkgxdev/pkgx/releases/download/v${version}/pkgx-${version}%2Blinux%2B${releaseCpu}-musl.tar.gz";
      hashes = {
        aarch64-linux = "ad8da727d846cbb5f93fd44e37271eccdc8ec55c5d125e1ed2a292eeefe7a10d";
        x86_64-linux = "91fe77291b6e990a9b68e08efb03298683ef2c86f937cc4696707d88c6677fb5";
      };
      license = lib.licenses.asl20;
      postInstall = ''
        install -Dm644 ${licenseFile} "$out/share/licenses/pkgx/LICENSE.txt"
      '';
    };

  pdfcraft =
    let
      version = "0.22.0";
      directory = "pdfcraft-cli-${version}-linux-${cpu}";
    in
    releaseCli {
      inherit version;
      pname = "pdfcraft-cli";
      url = "https://github.com/storytold/pdfcraft/releases/download/v${version}/${directory}.tar.gz";
      hashes = {
        aarch64-linux = "88bb4d5a08d112a54fb01713c0fafd2f746afd8c5ec92c30bc4d35bad63bfaa4";
        x86_64-linux = "c9420654f839b9fb7a84923bf0fcf2fb13d2aa847dba39c305d9138c6961fcfb";
      };
      binary = "${directory}/pdfcraft-cli";
      license = with lib.licenses; [
        mit
        asl20
      ];
      postInstall = ''
        mkdir -p "$out/share/licenses/pdfcraft-cli"
        cp -r ${directory}/LICENSE-* ${directory}/OFL-*.txt ${directory}/licenses \
          "$out/share/licenses/pdfcraft-cli/"
      '';
    };

  photocraft =
    let
      version = "0.23.1";
      directory = "photocraft-${version}-linux-${cpu}";
    in
    releaseCli {
      inherit version;
      pname = "photocraft-cli";
      url = "https://github.com/storytold/photocraft/releases/download/v${version}/${directory}.tar.gz";
      hashes = {
        aarch64-linux = "fcc81c38ae62c72fa9f4fd1ec3d18396493ba261662792d6995cc35905ce71d2";
        x86_64-linux = "4383aef67a07cc370ad250a6ed60015205d3e6c463faf3ff4b0f67b8178ccfc8";
      };
      binary = "${directory}/bin/photocraft-cli";
      license = with lib.licenses; [
        mit
        asl20
      ];
      postInstall = ''
        mkdir -p "$out/share/licenses"
        cp -r ${directory}/share/doc/photocraft "$out/share/licenses/photocraft-cli"
      '';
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

  cifer = pkgs.stdenv.mkDerivation rec {
    pname = "cifer";
    version = "1.2.0";
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/google-code-archive-downloads/v2/code.google.com/cifer/cifer-${version}.tar.gz";
      sha256 = "436816c1f9112b8b80cf974596095648d60ffd47eca8eb91fdeb19d3538ea793";
    };
    buildInputs = [ pkgs.readline ];
    env.NIX_CFLAGS_COMPILE = "-std=gnu17";
    makeFlags = [ "prefix=$(out)" ];
    postPatch = ''
      substituteInPlace Makefile \
        --replace-fail '-o $@ $(objects)' '-o $@ $(objects) $(LINKLIBS)' \
        --replace-fail '$(CFLAGS) $(LINKLIBS)' '$(CFLAGS)'
    '';
    meta.license = lib.licenses.gpl3Plus;
  };

  # Tools previously installed from the split Brewfiles but outside the shared CLI lists.
  imagePackages = with pkgs; [
    act
    age
    ansible
    argocd
    asdf-vm
    awscli2
    binutils
    binwalk
    chafa
    cifer
    clair
    cmctl
    coder
    ctop
    devspace
    dex2jar
    direnv
    dive
    dns2tcp
    docker-client
    docker-compose
    dockle
    exiv2
    fcrackzip
    fluxcd
    flux9s
    foremost
    freetds
    gemini-cli
    ghostscript
    gnupg
    hadolint
    hcloud
    istioctl
    john
    k9s
    kompose
    krb5
    krew
    kube-bench
    kube-linter
    kubebuilder
    kubeconform
    kubectl
    kubectx
    kubent
    kubernetes-helm
    kubescape
    kubeshark
    kustomize
    lazydocker
    lynis
    minio-client
    netpbm
    nmap
    openshift
    openssh
    opentofu
    packer
    pandoc
    pass
    pdfcraft
    photocraft
    pkgx
    pkl
    pngcheck
    podman
    podman-compose
    polaris
    popeye
    poppler-utils
    pwgen
    # Keep the shared default python3 and both versioned executables on PATH.
    (lib.setPrio 20 python312)
    (lib.setPrio 19 python313)
    rancher
    reg
    revolver
    rke
    rosa
    s3cmd
    skopeo
    socat
    sops
    sqlmap
    sshpass
    stern
    sysdig
    tcpflow
    tcpreplay
    terraform
    thc-hydra
    trivy
    ucspi-tcp
    vault
    vbindiff
    woff2
    yubikey-manager
    zapp
  ];
in
pkgs.buildEnv {
  name = "devenv-env";
  paths =
    lib.filter (
      pkg: !(lib.elem (lib.getName pkg) excluded) && lib.meta.availableOn pkgs.stdenv.hostPlatform pkg
    ) (sharedPackages ++ imagePackages)
    ++ [
      pkgs.glibcLocalesUtf8
      pkgs.cacert
    ];
  pathsToLink = [
    "/bin"
    "/sbin"
    "/etc/ssl/certs"
    "/lib/docker/cli-plugins"
    "/lib/locale"
    "/share/zsh"
  ];
}
