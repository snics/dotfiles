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
  flux9s
  fluxcd # Homebrew: flux
  # Homebrew: gcloud-cli. The plugin is how kubectl signs in to GKE.
  (google-cloud-sdk.withExtraComponents [ google-cloud-sdk.components.gke-gcloud-auth-plugin ])
  gws # Homebrew: googleworkspace-cli
  hcloud
  istioctl
  k9s
  kind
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
  openbao # `bao`, the open-source Vault fork
  openshift # Homebrew: openshift-cli
  opentofu
  packer
  polaris
  popeye
  rosa # Homebrew: rosa-cli
  stern
  terraform
  vault
]
