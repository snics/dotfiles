#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=nix/features/nod/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=nix/features/nod/sync-source.sh
source "$(dirname "${BASH_SOURCE[0]}")/sync-source.sh"

nod_begin -n
nod_prepare_source "$1" "$2" "$3"

backend_url=http://127.0.0.1:4310
runtime_env="$nod_dir/env/runtime.env"
current_setting=""
if [[ -s "$runtime_env" ]]; then
  current_setting=$(<"$runtime_env")
fi

dns_name=$(timeout --kill-after=1s 10s tailscale status --json 2>/dev/null | jq -er '
  select(.BackendState == "Running") | .Self.DNSName | strings | ascii_downcase | rtrimstr(".")
  | select(test("^[a-z0-9][a-z0-9.-]*\\z"))
') || dns_name=""
if [[ -n "$dns_name" ]]; then
  public_url="https://$dns_name:8443"
else
  # Keep the previous origin through a Tailscale outage, or use loopback on first boot.
  public_url=${current_setting#NOD_PUBLIC_URL=}
  public_url=${public_url:-http://localhost:4310}
  nod_log "waiting for Tailscale to publish Nod on HTTPS port 8443"
fi
if [[ "$current_setting" != "NOD_PUBLIC_URL=$public_url" ]]; then
  printf 'NOD_PUBLIC_URL=%s\n' "$public_url" > "$runtime_env"
fi

compose=(docker compose --file compose.yaml --env-file .env --env-file "$runtime_env")
version=$2
recreate=()
if [[ -f "$build_marker" && $(<"$build_marker") == "$version" ]]; then
  if ! image_names=$(timeout --kill-after=1s 30s "${compose[@]}" config --no-env-resolution --format json | jq -er '
    [.services[] | select(.build) | .image // error("Nod build has no image name")]
    | select(length > 0) | unique[]
  '); then
    nod_log "could not resolve Nod's locally built images" >&2
    exit 1
  fi
  mapfile -t local_images <<< "$image_names"
  if ! timeout --kill-after=1s 30s docker image inspect "${local_images[@]}" >/dev/null 2>&1; then
    nod_log "locally built Nod images are missing from Colima"
    recreate=(--force-recreate)
  fi
else
  recreate=(--force-recreate)
fi
if ((${#recreate[@]})); then
  nod_log "building Nod images for $version"
  timeout --kill-after=15s 60m "${compose[@]}" build
fi

# Recreate after a build to pick up the new images and refresh the runtime's bind mount.
timeout --kill-after=15s 20m "${compose[@]}" up -d --no-build --wait --wait-timeout 600 "${recreate[@]}"
if ((${#recreate[@]})); then
  nod_write_marker "$build_marker" "$version"
fi
timeout --kill-after=5s 2m docker image prune -f >/dev/null || nod_log "could not prune dangling Docker images" >&2
timeout --kill-after=5s 2m docker builder prune -f --filter until=168h >/dev/null || nod_log "could not prune old Docker build cache" >&2

probe() {
  # Nod rejects Host values other than the configured public origin's host and port.
  curl -fsS --noproxy '*' --max-time 10 --header "Host: ${public_url#*://}" "$backend_url/" >/dev/null
}
check_port_owner() {
  local listeners status=0 field pid="" name vm_dir="$HOME/.colima/_lima/colima"
  listeners=$(lsof -nP -iTCP:4310 -sTCP:LISTEN -Fpc 2>&1) || status=$?
  if ((status == 1)) && [[ -z "$listeners" ]]; then
    return 0
  fi
  if ((status != 0)); then
    nod_log "could not check listeners on port 4310 (lsof exit $status): $listeners" >&2
    return 1
  fi
  while IFS= read -r field; do
    case "$field" in
      p*) pid=${field#p} ;;
      c*)
        name=${field#c}
        # Colima can forward ports via Lima's SSH master or its gRPC host agent.
        if [[ "$name" == ssh && $(ps -ww -p "$pid" -o command= 2>/dev/null) == *"$vm_dir/ssh.sock"* ]] ||
          [[ "$name" == limactl && -r "$vm_dir/ha.pid" && "$pid" == "$(<"$vm_dir/ha.pid")" ]]; then
          continue
        fi
        nod_log "port 4310 is held by $name (PID $pid), skipping Nod server recreation" >&2
        return 1
        ;;
    esac
  done <<< "$listeners"
}

probe_status=0
probe || probe_status=$?
case "$probe_status" in
  0) ;;
  7|28|52|56)
    check_port_owner
    last_recreate="$nod_dir/last-port-recreate"
    last=0
    [[ ! -s "$last_recreate" ]] || last=$(<"$last_recreate")
    now=$(date +%s)
    if [[ "$last" =~ ^[0-9]+$ ]] && ((now - 10#$last < 3600)); then
      nod_log "Nod's loopback connection failed, server recreation is limited to once per hour" >&2
      exit 1
    fi
    # Record the attempt before making changes so failed recreations are also rate limited.
    nod_write_marker "$last_recreate" "$now"
    nod_log "Nod's loopback connection failed (curl exit $probe_status), recreating the server (Colima #1660)"
    timeout --kill-after=15s 12m "${compose[@]}" up -d --no-build --no-deps --force-recreate --wait --wait-timeout 600 server
    if ! probe; then
      nod_log "Nod's loopback probe still fails after server recreation" >&2
      exit 1
    fi
    ;;
  *)
    nod_log "Nod's loopback probe failed (curl exit $probe_status), skipping server recreation" >&2
    exit 1
    ;;
esac

if [[ -n "$dns_name" ]]; then
  if ! timeout --kill-after=5s 30s tailscale serve --bg --https=8443 "$backend_url" </dev/null; then
    nod_log "could not publish Nod on Tailscale HTTPS port 8443" >&2
    exit 1
  fi
fi
