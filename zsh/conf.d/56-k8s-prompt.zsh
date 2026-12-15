# Kubernetes context in the Starship prompt only where it matters (decided 2026-12-16).
#
# Starship's kubernetes segment shows only while STARSHIP_KUBE is set
# (zsh/.config/starship.toml: detect_env_vars). It is set
#   1. in Kubernetes projects: the directory or its git root holds kustomization,
#      Helm charts, helmfile/skaffold/Tilt files, k8s/manifests/charts/clusters/
#      flux-system folders, or the directory has YAML manifests (apiVersion + kind);
#   2. for the rest of this shell (tab) after the first Kubernetes command
#      (kubectl, k9s, helm, flux, …) — the cluster you just touched stays visible.
# The project check runs on cd only, so the prompt itself stays fast.

autoload -Uz add-zsh-hook

typeset -ga _k8s_prompt_tools=(
  kubectl k k9s helm helmfile kubectx kubens kctx kns flux kustomize stern
  kubie kubecolor skaffold tilt argocd velero kind minikube
)
typeset -gi _k8s_prompt_sticky=0

# 0 when $PWD (or its git root) looks like a Kubernetes project.
_k8s_prompt_project() {
  local d root
  local -a dirs=("$PWD")
  root=$(git rev-parse --show-toplevel 2>/dev/null) && [[ $root != "$PWD" ]] && dirs+=("$root")
  for d in "${dirs[@]}"; do
    [[ -e $d/kustomization.yaml || -e $d/kustomization.yml || -e $d/Chart.yaml ||
       -e $d/helmfile.yaml || -e $d/skaffold.yaml || -e $d/Tiltfile ||
       -d $d/k8s || -d $d/kubernetes || -d $d/manifests || -d $d/charts ||
       -d $d/clusters || -d $d/flux-system ]] && return 0
  done
  # Plain manifests in this directory: look at the first YAML files only.
  local f
  for f in "$PWD"/*.(yaml|yml)(N.[1,20]); do
    command grep -q -m1 '^apiVersion:' "$f" 2>/dev/null &&
      command grep -q -m1 '^kind:' "$f" 2>/dev/null && return 0
  done
  return 1
}

_k8s_prompt_update() {
  if (( _k8s_prompt_sticky )) || _k8s_prompt_project; then
    export STARSHIP_KUBE=1
  else
    unset STARSHIP_KUBE
  fi
}

# Any word of the command line that is a k8s tool (also `watch kubectl …`, `sudo k9s`).
_k8s_prompt_preexec() {
  (( _k8s_prompt_sticky )) && return
  local w
  for w in ${(z)1} ${(z)2}; do
    if (( ${_k8s_prompt_tools[(Ie)${w:t}]} )); then
      _k8s_prompt_sticky=1
      export STARSHIP_KUBE=1
      return
    fi
  done
}

add-zsh-hook chpwd _k8s_prompt_update
add-zsh-hook preexec _k8s_prompt_preexec
_k8s_prompt_update
