# shellcheck shell=bash
nod_dir="$HOME/.local/share/nod"
compose_dir="$nod_dir/src/deployment/self-host"

nod_log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

nod_begin() {
  umask 077
  if [[ ! -f "$nod_dir/env/.env" || ! -r "$nod_dir/env/.env" ]]; then
    nod_log "waiting for secrets"
    exit 0
  fi

  # Holding this descriptor prevents a backup, source sync, and watchdog run from overlapping.
  exec 9>>"$nod_dir/.lock"
  flock -E 75 "$@" 9 || {
    local status=$?
    ((status == 75)) || exit "$status"
    nod_log "Nod is busy; skipping this run"
    exit 0
  }

  if [[ ! -s "$nod_dir/source-version" || ! -f "$compose_dir/compose.yaml" ]]; then
    nod_log "waiting for Nod source activation"
    exit 0
  fi
  if [[ ! -r "$compose_dir/.env" ]]; then
    nod_log "waiting for secrets"
    exit 0
  fi

  cd "$compose_dir" || exit 1
  unset DOCKER_CONTEXT COMPOSE_PROJECT_NAME NOD_PUBLIC_URL DATABASE_URL
  unset NOD_AUTH_TOKEN NOD_VAULT_KEY NOD_POSTGRES_PASSWORD
  export DOCKER_HOST="unix://$HOME/.colima/default/docker.sock"
  export PORT=4310 NOD_BIND_ADDRESS=127.0.0.1 NOD_ENV_FILE=.env
  # Tailscale serves HTTPS, so the bundled Caddy profile stays disabled.
  export COMPOSE_PROFILES=""
}

nod_wait_for_docker() {
  # Calling the API also wakes a lazy dockerd (Colima #1637).
  if timeout --kill-after=1s 4s docker info >/dev/null 2>&1; then
    return
  fi
  nod_log "waiting for Colima's Docker daemon"
  if ! timeout --kill-after=1s 594s bash -c '
    until timeout --foreground --kill-after=1s 4s docker info >/dev/null 2>&1; do
      sleep 5
    done
  '; then
    nod_log "Docker did not respond within 10 minutes" >&2
    return 1
  fi
}
