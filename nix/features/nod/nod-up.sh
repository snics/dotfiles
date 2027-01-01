#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=nix/features/nod/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=nix/features/nod/sync-source.sh
source "$(dirname "${BASH_SOURCE[0]}")/sync-source.sh"

claim_recovery() {
  local marker=$1 interval=$2 action=$3 last=0 now
  now=$(date +%s) || return 1
  if [[ -s "$marker" ]]; then
    last=$(<"$marker") || return 1
  fi
  if [[ "$last" =~ ^[0-9]+$ ]] && ((now - 10#$last < interval)); then
    nod_log "$action is limited to once every $((interval / 60)) minutes" >&2
    return 1
  fi
  # Record the attempt before making changes so failed attempts are also rate limited.
  nod_write_marker "$marker" "$now"
}

colima_instance() {
  local job
  job=$(timeout --kill-after=1s 5s launchctl print "gui/$UID/$1" 2>/dev/null) || return 1
  awk '/^[[:blank:]]*pid = [0-9]+$/ { pid = $3; exit } END { print (pid ? pid : "idle") }' <<<"$job"
}

recover_colima() {
  local label=$1 before=$2 instance status code=0
  instance=$(colima_instance "$label") || instance=""
  if [[ -z "$instance" || "$instance" != "$before" ]]; then
    rm -f -- "$colima_failure"
    nod_log "Colima's LaunchAgent changed during the Docker wait; checking again on the next run"
    return
  fi

  status=$(COLIMA_HOME="$HOME/.colima" timeout --kill-after=1s 15s colima status default 2>&1) || code=$?
  case "$code" in
    0)
      rm -f -- "$colima_failure"
      nod_log "Colima reports its VM is running; the next watchdog run will check Docker again"
      return
      ;;
    1) nod_log "Colima VM status failed: $status" >&2 ;;
    124|137) nod_log "Colima VM status timed out" >&2 ;;
    *)
      rm -f -- "$colima_failure"
      nod_log "could not determine Colima's VM status (exit $code): $status" >&2
      return
      ;;
  esac

  if [[ ! -f "$colima_failure" || $(<"$colima_failure") != "$instance" ]]; then
    nod_write_marker "$colima_failure" "$instance"
    nod_log "will restart Colima if its VM is still unhealthy on the next watchdog run"
    return
  fi
  if [[ $(colima_instance "$label") != "$instance" ]]; then
    rm -f -- "$colima_failure"
    return
  fi
  claim_recovery "$nod_dir/last-colima-restart" 1800 "Colima agent restart" || return
  rm -f -- "$colima_failure"
  nod_log "restarting Colima's LaunchAgent after two consecutive failed VM status checks"
  if ! COLIMA_HOME="$HOME/.colima" timeout --kill-after=1s 30s colima stop default; then
    nod_log "Colima did not stop gracefully; forcing the VM to stop" >&2
    # Colima 0.10.3 still queries the guest before reaching Lima even with --force.
    if ! LIMA_HOME="$HOME/.colima/_lima" timeout --kill-after=1s 30s limactl stop --force colima; then
      nod_log "could not force Colima to stop" >&2
    fi
  fi
  local -a kickstart=(kickstart)
  local after_stop
  after_stop=$(colima_instance "$label") || after_stop=""
  if [[ "$after_stop" == "$instance" && "$instance" != idle ]]; then
    kickstart+=(-k)
  elif [[ -n "$after_stop" && "$after_stop" != idle ]]; then
    nod_log "launchd already started a new Colima process"
    return
  fi
  if ! timeout --kill-after=1s 30s launchctl "${kickstart[@]}" "gui/$UID/$label"; then
    nod_log "could not kickstart Colima's LaunchAgent ($label)" >&2
  fi
}

nod_require_secrets
nod_begin -n
colima_failure="$nod_dir/colima-status-failed"
starting_instance=$(colima_instance "$4") || starting_instance=""
if ! nod_wait_for_docker; then
  recover_colima "$4" "$starting_instance"
  exit 1
fi
rm -f -- "$colima_failure"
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
  local_images=()
  while IFS= read -r image; do
    local_images+=("$image")
  done <<< "$image_names"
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

restart_unhealthy_services() {
  local services service
  local -a unhealthy=()
  if ! services=$(timeout --kill-after=1s 30s "${compose[@]}" ps --format json --orphans=false | jq -rs '
    [.[] | if type == "array" then .[] else . end
      | select(.State == "running" and .Health == "unhealthy")
      | .Service | strings | select(length > 0)] | unique[]
  '); then
    nod_log "could not inspect Nod Compose service health" >&2
    return 1
  fi
  if [[ -z "$services" ]]; then
    nod_log "Nod Compose reported no running unhealthy services" >&2
    return 1
  fi
  while IFS= read -r service; do
    unhealthy+=("$service")
  done <<< "$services"
  claim_recovery "$nod_dir/last-health-restart" 3600 "Nod unhealthy service restart" || return 1
  nod_log "restarting unhealthy Nod services: ${unhealthy[*]}"
  if ! timeout --kill-after=5s 2m "${compose[@]}" restart --no-deps -- "${unhealthy[@]}"; then
    nod_log "could not restart the unhealthy Nod services" >&2
    return 1
  fi
}

# Recreate after a build to pick up the new images and refresh the runtime's bind mount.
up=(timeout --kill-after=15s 20m "${compose[@]}" up -d --no-build --wait --wait-timeout 600)
if ! "${up[@]}" ${recreate[@]+"${recreate[@]}"}; then
  nod_log "Nod Compose up failed; checking for unhealthy services" >&2
  restart_unhealthy_services
  if ! "${up[@]}"; then
    nod_log "Nod Compose up still fails after restarting the unhealthy services" >&2
    exit 1
  fi
fi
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
    claim_recovery "$nod_dir/last-port-recreate" 3600 "Nod server recreation after a loopback failure"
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
