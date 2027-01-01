#!/usr/bin/env bash
# shellcheck disable=SC2016
# nix-eval — a persistent Lima Linux VM that evaluates the nix/ flake.
#
# Evaluation is pure and platform independent, so a Linux VM can instantiate
# every darwinConfiguration (drvPath) and catch type errors, missing options,
# unavailable or unfree packages — without a Mac VM. It cannot build or
# activate darwin systems; use _test/nix-lab.sh (Tart macOS VM) for that.
#
# Lima mounts the host's $HOME read-only into the VM at the same path, so any
# worktree under $HOME is visible as-is — several agents can evaluate their
# own checkouts concurrently.
#
# Usage: _test/nix-eval.sh <command> [args]
#   up                       create (if needed) and start the VM, install Nix
#   hosts                    list hosts from the registry of THIS checkout
#   eval [host...]           instantiate darwin systems (default: every host)
#   check                    nix flake check --no-build --all-systems
#   fmt [--check]            format nix/**/*.nix with the flake's nixfmt (writes on the host)
#   run <cmd...>             run a command in the VM (cwd: this checkout)
#   stop | destroy
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VM="${NIX_EVAL_VM:-nix-eval}"
NIX="/nix/var/nix/profiles/default/bin/nix"
NIXF="--extra-experimental-features 'nix-command flakes'"

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*" >&2; }

command -v limactl >/dev/null || die "limactl not found (brew install lima)"
case "$REPO" in "$HOME"/*) ;; *) die "checkout must live under \$HOME (Lima mounts only \$HOME)";; esac

vm_status() { limactl list --format '{{.Status}}' "$VM" 2>/dev/null || true; }

in_vm() { limactl shell --workdir "$REPO" "$VM" -- bash -lc "$*"; }

cmd_up() {
  if [[ -z "$(vm_status)" ]]; then
    info "Creating Lima VM $VM (Ubuntu, host \$HOME mounted read-only)"
    limactl create --name="$VM" --cpus=4 --memory=6 --disk=60 --tty=false template:default
  fi
  [[ "$(vm_status)" == "Running" ]] || limactl start --tty=false "$VM"
  if in_vm "test -x $NIX"; then
    info "Nix present: $(in_vm "$NIX --version")"
  else
    info "Installing Nix (official installer, multi-user)"
    in_vm 'curl -sSfL https://channels.nixos.org/nix-latest/nix-installer | sh -s -- install linux --no-confirm --enable-flakes --extra-conf "trusted-users = root $(id -un)"'
  fi
}

# Booting reads nothing from stdin: `run` passes its stdin (an expression, say) to the command.
ensure_up() { [[ "$(vm_status)" == "Running" ]] || cmd_up </dev/null; }

flake() { echo "path:$REPO/nix"; }

cmd_hosts() {
  ensure_up
  in_vm "$NIX $NIXF eval --json '$(flake)#darwinConfigurations' --apply builtins.attrNames" \
    | tr -d '[]"' | tr ',' '\n' | sed '/^$/d'
}

cmd_eval() {
  ensure_up
  local hosts=("$@")
  if [[ ${#hosts[@]} -eq 0 ]]; then
    # Not `mapfile < <(cmd_hosts)`: a failing process substitution would leave an empty
    # list and "evaluate" zero hosts successfully.
    local list
    list="$(cmd_hosts)" || die "could not list the hosts in nix/hosts/hosts.toml"
    mapfile -t hosts <<<"$list"
    [[ -n "${hosts[0]:-}" ]] || die "the registry lists no hosts"
  fi
  local failed=0
  for h in "${hosts[@]}"; do
    info "Instantiating darwinConfigurations.$h"
    if in_vm "$NIX $NIXF eval --raw '$(flake)#darwinConfigurations.$h.config.system.build.toplevel.drvPath'"; then
      echo
    else
      echo "FAIL: $h" >&2
      failed=$((failed + 1))
    fi
  done
  [[ $failed -eq 0 ]] || die "$failed host(s) failed to evaluate"
  info "All hosts evaluate"
}

cmd_check() {
  ensure_up
  in_vm "$NIX $NIXF flake check --no-build --all-systems '$(flake)'"
}

# The VM sees $HOME read-only: format a copy inside the VM, apply the diff on the host.
cmd_fmt() {
  ensure_up
  local tmp="/tmp/nixfmt-$$" diff
  diff="$(in_vm "set -e; rm -rf $tmp; mkdir -p $tmp; cp -R nix $tmp/; sys=\$(uname -m)-linux; \
    (cd $tmp && $NIX $NIXF run \"path:$REPO/nix#formatter.\$sys\" -- \$(find nix -name '*.nix' | sort)) >&2; \
    { diff -ru nix $tmp/nix | sed 's#$tmp/##'; } || true; rm -rf $tmp")" || die "nixfmt failed"
  if [[ -z "$diff" ]]; then info "nix/ is formatted"; return 0; fi
  if [[ "${1:-}" == "--check" ]]; then printf '%s\n' "$diff"; die "nix/ needs formatting (run: _test/nix-eval.sh fmt)"; fi
  (cd "$REPO" && printf '%s\n' "$diff" | patch -p0 --quiet)
  info "Formatted: $(printf '%s\n' "$diff" | grep -c '^+++ ') file(s)"
}

case "${1:-}" in
  up) cmd_up ;;
  fmt) shift; cmd_fmt "$@" ;;
  hosts) cmd_hosts ;;
  eval) shift; cmd_eval "$@" ;;
  check) cmd_check ;;
  run) shift; ensure_up; in_vm "$*" ;;
  stop) limactl stop "$VM" ;;
  destroy) limactl delete --force "$VM" ;;
  *) sed -n '2,21p' "$0"; exit 1 ;;
esac
