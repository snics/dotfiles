{
  pkgs,
  pkgsUnstable,
  lib,
}:

with pkgs;
[
  ansible
  argocd
  awscli2 # Homebrew: awscli
  cmctl
  coder
  devspace
  flux9s
  fluxcd # Homebrew: flux
  hcloud
  istioctl
  k9s
  kind
  kompose
  krew
  krr
  kube-bench
  kube-linter
  kubebuilder
  kubeconform
  kubectl # Homebrew: kubernetes-cli
  kubectx
  kubent
  kubernetes-helm # Homebrew: helm
  kubescape
  kubeshark
  kustomize
  # minikube bundles its own bin/kubectl; the standalone kubectl above wins.
  (lib.lowPrio minikube)
  openshift # Homebrew: openshift-cli
  opentofu
  packer
  polaris
  popeye
  rancher # Homebrew: rancher-cli
  rke
  rosa # Homebrew: rosa-cli
  s3cmd
  stern
  terraform
  vault
]
