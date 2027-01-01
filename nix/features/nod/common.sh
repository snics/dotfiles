# shellcheck shell=bash
nod_dir="$HOME/.local/share/nod"
compose_dir="$nod_dir/src/deployment/self-host"
backup_root="$HOME/Backups/nod"
# The launch agents use these paths for their shared deployment state.
# shellcheck disable=SC2034
readonly source_marker="$nod_dir/source-version" \
  build_marker="$nod_dir/build-version" \
  sync_marker="$nod_dir/pending-source-version"

nod_log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

nod_require_secrets() {
  umask 077
  if [[ ! -f "$nod_dir/env/.env" || ! -r "$nod_dir/env/.env" ]]; then
    nod_log "waiting for secrets"
    exit 0
  fi
}

nod_begin() {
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
  printf '%s\n' "$value" > "$path.tmp" || return 1
  mv -T -- "$path.tmp" "$path"
}

nod_usable_backup() {
  local backup=$1 file size
  [[ -d "$backup" && ! -L "$backup" ]] || return 1
  for file in complete .env source-commit postgres.dump server-data.tar.gz \
    workspace-data.tar.gz workspace-tools.tar.gz browser-data.tar.gz; do
    [[ -f "$backup/$file" && -s "$backup/$file" && ! -L "$backup/$file" ]] || return 1
  done
  [[ $(<"$backup/complete") == nod-self-host-backup-v1 &&
    $(<"$backup/source-commit") =~ ^[0-9a-f]{40}$ &&
    $(head -c 5 -- "$backup/postgres.dump") == PGDMP ]] || return 1
  size=$(stat -c %s -- "$backup/postgres.dump") && ((size > 5)) || return 1
  # Older snapshots have the upstream completion marker but no recorded size.
  [[ ! -e "$backup/dump-size" || $(<"$backup/dump-size") == "$size" ]]
}

# Track nightly and pre-update attempts, including failures before Docker is available.
nod_track_backup() (
  local backup_started=false
  trap 'nod_finish_backup "$?"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  "$@"
)

nod_start_tracked_backup() {
  # The caller holds the Nod lock. A dead PID leaves evidence of an interrupted run.
  nod_write_marker "$nod_dir/backup-running" "${BASHPID:-$$}"
  backup_started=true
}

nod_finish_backup() {
  local result=failed tmp
  if [[ "$1" == 0 ]]; then
    result=ok
  fi
  # A nightly run can time out on the lock while a pre-update backup is still running.
  tmp=$(mktemp "$nod_dir/.backup-result.XXXXXX")
  printf '%s\n' "$result" >"$tmp"
  mv -T -- "$tmp" "$nod_dir/backup-last-result"
  if [[ "$backup_started" == true ]]; then
    rm -f -- "$nod_dir/backup-running"
  fi
}

# Run under the caller's lock. The subshell keeps staging cleanup local to the backup.
nod_backup() (
  export LC_ALL=C
  local destination staging path usage size available required index=0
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

  # Timestamp names sort oldest first. Count only successfully published backups.
  for path in "$backup_root"/*; do
    if [[ ${path##*/} =~ ^[0-9]{8}T[0-9]{6}Z$ ]] && nod_usable_backup "$path"; then
      backups+=("$path")
    fi
  done
  if ((${#backups[@]} > 0)); then
    if ! usage=$(du -sk -- "${backups[${#backups[@]} - 1]}"); then
      nod_log "could not measure the latest complete Nod backup" >&2
      return 1
    fi
    size=${usage%%$'\t'*}
    if [[ ! "$size" =~ ^[0-9]+$ ]]; then
      nod_log "could not read the latest complete Nod backup size" >&2
      return 1
    fi
    # Allow 20 percent growth and 64 MiB of additional headroom, in KiB.
    required=$((size + size / 5 + 64 * 1024))
    while true; do
      if ! available=$(df -k --output=avail -- "$backup_root" | awk 'NR == 2 { print $1 }') ||
        [[ ! "$available" =~ ^[0-9]+$ ]]; then
        nod_log "could not determine free space for Nod backups" >&2
        return 1
      fi
      if ((available >= required)); then
        break
      fi
      if ((${#backups[@]} - index <= 2)); then
        nod_log "insufficient space for Nod backup: need $required KiB, have $available KiB; keeping the remaining complete backups" >&2
        return 1
      fi
      nod_log "pruning oldest Nod backup to free space: ${backups[index]}"
      rm -rf -- "${backups[index]}"
      index=$((index + 1))
    done
  fi

  # Publish only complete backups. Upstream backup.sh requires a new destination.
  staging=$(mktemp -d "$backup_root/.pending.XXXXXX")
  trap 'rm -rf -- "$staging"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  nod_log "backing up Nod to $destination"
  if ! timeout --verbose --kill-after=2m 4h /bin/sh backup.sh "$staging/backup" ||
    ! nod_usable_backup "$staging/backup"; then
    nod_log "backup failed before completion" >&2
    return 1
  fi
  # Read the entire custom-format dump using the same PostgreSQL version that wrote it.
  if ! timeout --kill-after=5s 15m docker compose --file compose.yaml --env-file .env \
    exec -T postgres pg_restore --file=/dev/null <"$staging/backup/postgres.dump"; then
    nod_log "could not read the completed PostgreSQL dump" >&2
    return 1
  fi
  size=$(stat -c %s -- "$staging/backup/postgres.dump")
  nod_write_marker "$staging/backup/dump-size" "$size"
  mv -T -- "$staging/backup" "$destination"

  # Keep the new backup and the six newest remaining snapshots, even if the clock moved back.
  for ((; index + 6 < ${#backups[@]}; index++)); do
    rm -rf -- "${backups[index]}"
  done
  nod_log "backup ready at $destination"
)
