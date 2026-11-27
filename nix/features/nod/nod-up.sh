#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=nix/features/nod/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

nod_begin -n
nod_wait_for_docker

tailscale=/run/current-system/sw/bin/tailscale
backend_url=http://127.0.0.1:4310
runtime_env="$nod_dir/env/runtime.env"
current_setting=""
if [[ -s "$runtime_env" ]]; then
  current_setting=$(<"$runtime_env")
fi

dns_name=$(timeout --kill-after=1s 10s "$tailscale" status --json 2>/dev/null | jq -er '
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
version=$(<"$nod_dir/source-version")
build_marker="$nod_dir/build-version"
recreate=()
if [[ ! -f "$build_marker" || $(<"$build_marker") != "$version" ]]; then
  nod_log "building Nod images for $version"
  timeout --kill-after=15s 60m "${compose[@]}" build
  # A source update can also replace the read-only bind mount in the runtime service.
  recreate=(--force-recreate)
fi

timeout --kill-after=15s 20m "${compose[@]}" up -d --no-build --wait --wait-timeout 600 "${recreate[@]}"
if ((${#recreate[@]})); then
  printf '%s\n' "$version" > "$build_marker"
fi

probe() {
  # Nod rejects Host values other than the configured public origin's host and port.
  curl -fsS --noproxy '*' --max-time 10 --header "Host: ${public_url#*://}" "$backend_url/" >/dev/null
}
if ! probe; then
  nod_log "Nod's loopback port is unreachable; recreating the server (Colima #1660)"
  timeout --kill-after=15s 12m "${compose[@]}" up -d --no-build --no-deps --force-recreate --wait --wait-timeout 600 server
  if ! probe; then
    nod_log "Nod's loopback port is still unreachable" >&2
    exit 1
  fi
fi

if [[ -n "$dns_name" ]]; then
  if ! timeout --kill-after=5s 30s "$tailscale" serve --bg --https=8443 "$backend_url" </dev/null; then
    nod_log "could not publish Nod on Tailscale HTTPS port 8443" >&2
    exit 1
  fi
fi
