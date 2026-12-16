# Kubernetes context in the Starship prompt only where it matters (decided 2026-12-16).
#
# Starship's kubernetes segment shows only while STARSHIP_KUBE is set
# (zsh/.config/starship.toml: detect_env_vars). It is set
#   1. in Kubernetes projects: the directory or its git root holds kustomization,
#      Helm charts, helmfile/skaffold/Tilt files, k8s/manifests/charts/clusters/
#      flux-system/gitops/kubespray/helm/helmfile.d/kustomize/argocd folders, or
#      the directory has YAML manifests (apiVersion + kind);
#   2. for the rest of this shell (tab) after the first Kubernetes command
#      (kubectl, k9s, helm, flux, …) — the cluster you just touched stays visible.
# The project check runs on cd only, so the prompt itself stays fast.
#
# Dangerous namespaces (kube-*, *-system, cattle-*, openshift-*, default, …) get a
# yellow warning triangle in the prompt (57-prompt-variants.zsh reads
# _k8s_prompt_warn). The namespace is looked up only after a Kubernetes command
# or when a kubeconfig file changed (mtime), never on every prompt. Local kind
# clusters never warn. The list: _docs/prompt/README.md, "Dangerous namespaces".

autoload -Uz add-zsh-hook

typeset -ga _k8s_prompt_tools=(
  kubectl k k9s helm helmfile kubectx kubens kctx kns flux kustomize stern
  kubie kubecolor skaffold tilt argocd velero kind minikube
)
typeset -gi _k8s_prompt_sticky=0 _k8s_prompt_ran=0
typeset -g _k8s_prompt_warn='' _k8s_prompt_stamp=''   # warn: '' | ns | default
# Kubernetes system and operator namespaces, Rancher (cattle-*, fleet-*, cluster
# and project IDs), OpenShift and ACM. Researched 2026-12-16 from the upstream docs.
typeset -g _k8s_prompt_danger_re='^(default|local|.+-system|kube-.+|cattle-.+|fleet-(default|local)|cluster-fleet-.+|c-([bcdfghjklmnpqrstvwxz2456789]{5}|m-[a-z0-9]{8})(-p-[bcdfghjklmnpqrstvwxz2456789]{5})?|p-[bcdfghjklmnpqrstvwxz2456789]{5}|openshift(-.+)?|open-cluster-management(-.+)?|multicluster-engine|hive|hypershift|local-cluster|tigera-.+|calico-.+|cilium-secrets|ingress-nginx|traefik|istio-ingress|cert-manager(-operator)?|external-secrets(-operator)?|vault(-secrets-operator)?|argocd|rook-ceph|kyverno|neuvector|kubewarden|velero|security-scan|rancher-alerting-drivers)$'

# 0 when $PWD (or its git root) looks like a Kubernetes project.
_k8s_prompt_project() {
  local d root
  local -a dirs=("$PWD")
  root=$(git rev-parse --show-toplevel 2>/dev/null) && [[ $root != "$PWD" ]] && dirs+=("$root")
  for d in "${dirs[@]}"; do
    [[ -e $d/kustomization.yaml || -e $d/kustomization.yml || -e $d/Chart.yaml ||
       -e $d/helmfile.yaml || -e $d/skaffold.yaml || -e $d/Tiltfile ||
       -d $d/k8s || -d $d/kubernetes || -d $d/manifests || -d $d/charts ||
       -d $d/clusters || -d $d/flux-system || -d $d/gitops || -d $d/kubespray ||
       -d $d/helm || -d $d/helmfile.d || -d $d/kustomize || -d $d/argocd ]] && return 0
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
  local w
  for w in ${(z)1} ${(z)2}; do
    if (( ${_k8s_prompt_tools[(Ie)${w:t}]} )); then
      _k8s_prompt_sticky=1 _k8s_prompt_ran=1
      export STARSHIP_KUBE=1
      return
    fi
  done
}

# Sets _k8s_prompt_warn for the current context's namespace.
_k8s_prompt_ns_check() {
  if [[ -z ${STARSHIP_KUBE-} ]] || (( ! $+commands[kubectl] )); then
    _k8s_prompt_warn='' _k8s_prompt_stamp=''   # look again when the segment comes back
    return
  fi
  zmodload -F zsh/stat b:zstat 2>/dev/null
  local f stamp=''
  local -a mt
  for f in ${(s.:.)${KUBECONFIG:-$HOME/.kube/config}}; do
    [[ -e $f ]] && zstat -A mt +mtime -- "$f" 2>/dev/null && stamp+="$f:$mt[1];"
  done
  (( _k8s_prompt_ran )) || [[ $stamp != "$_k8s_prompt_stamp" ]] || return 0
  _k8s_prompt_ran=0 _k8s_prompt_stamp=$stamp
  local out ctx ns
  out=$(command kubectl config view --minify \
    -o 'jsonpath={.contexts[0].name}{"\t"}{.contexts[0].context.namespace}' 2>/dev/null)
  ctx=${out%%$'\t'*} ns=${out#*$'\t'}
  [[ $out == *$'\t'* ]] || ns=''
  if [[ -z $ctx || $ctx == kind-* ]]; then
    _k8s_prompt_warn=''
  elif [[ -z $ns ]]; then
    _k8s_prompt_warn=default
  elif [[ $ns =~ $_k8s_prompt_danger_re ]]; then
    _k8s_prompt_warn=ns
  else
    _k8s_prompt_warn=''
  fi
}

add-zsh-hook chpwd _k8s_prompt_update
add-zsh-hook preexec _k8s_prompt_preexec
add-zsh-hook precmd _k8s_prompt_ns_check
_k8s_prompt_update
