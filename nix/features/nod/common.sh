# shellcheck shell=bash
nod_dir="$HOME/.local/share/nod"
compose_dir="$nod_dir/src/deployment/self-host"
# The launch agents use these paths for their shared deployment state.
# shellcheck disable=SC2034
readonly source_marker="$nod_dir/source-version" \
  build_marker="$nod_dir/build-version" \
  sync_marker="$nod_dir/pending-source-version"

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
  local status=0
  flock -E 75 "$@" 9 || status=$?
  case "$status" in
    0) ;;
    75) nod_log "Nod is busy, skipping this run" >&2; exit "$status" ;;
    *) nod_log "could not lock Nod (flock exit $status)" >&2; exit "$status" ;;
  esac

  if [[ ! -d "$compose_dir" ]]; then
    nod_log "Nod's self-host directory is missing: $compose_dir" >&2
    exit 1
  fi
  if [[ ! -f "$compose_dir/.env" || ! -r "$compose_dir/.env" ]]; then
    nod_log "Nod's installation .env is missing or unreadable" >&2
    exit 1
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

nod_write_marker() {
  local path=$1 value=$2
  printf '%s\n' "$value" > "$path.tmp"
  mv -T -- "$path.tmp" "$path"
}

# Run under the caller's lock. The subshell keeps staging cleanup local to the backup.
nod_backup() (
  export LC_ALL=C
  local backup_root="$HOME/Backups/nod" destination staging path index
  local -a backups=()
  mkdir -p "$backup_root"

  # Any staging directory still present under this lock is from an interrupted backup.
  shopt -s nullglob
  for path in "$backup_root"/.pending.*; do
    if [[ -d "$path" && ! -L "$path" ]]; then
      rm -rf -- "$path"
    fi
  done

  destination="$backup_root/$(date -u '+%Y%m%dT%H%M%SZ')"
  if [[ -e "$destination" || -L "$destination" ]]; then
    nod_log "backup destination already exists: $destination" >&2
    return 1
  fi

  # Publish only complete backups. Upstream backup.sh requires a new destination.
  staging=$(mktemp -d "$backup_root/.pending.XXXXXX")
  trap 'rm -rf -- "$staging"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  nod_log "backing up Nod to $destination"
  if ! timeout --verbose --kill-after=2m 4h /bin/sh backup.sh "$staging/backup" ||
    [[ ! -f "$staging/backup/complete" || $(<"$staging/backup/complete") != nod-self-host-backup-v1 ]]; then
    nod_log "backup failed before completion" >&2
    return 1
  fi
  mv -T -- "$staging/backup" "$destination"

  # Keep the new backup even if the wall clock moved back. Other timestamps sort oldest first.
  for path in "$backup_root"/*; do
    if [[ "$path" != "$destination" && -d "$path" && ! -L "$path" && ${path##*/} =~ ^[0-9]{8}T[0-9]{6}Z$ &&
      -f "$path/complete" && $(<"$path/complete") == nod-self-host-backup-v1 ]]; then
      backups+=("$path")
    fi
  done
  for ((index = 0; index + 6 < ${#backups[@]}; index++)); do
    rm -rf -- "${backups[index]}"
  done
  nod_log "backup ready at $destination"
)
