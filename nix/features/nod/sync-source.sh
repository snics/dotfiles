# shellcheck shell=bash
nod_backup_before_sync() {
  local source_tree=$1 source_version=$2 deployed_version=$3
  local compose_file=compose.yaml project volumes
  # Resolve the project from .env, including on a fresh checkout with no source yet.
  if [[ ! -f "$compose_file" ]]; then
    compose_file="$source_tree/deployment/self-host/compose.yaml"
  fi
  if ! project=$(timeout --kill-after=1s 30s docker compose --file "$compose_file" --env-file .env \
    config --no-env-resolution --format json | jq -er '.name | strings | select(length > 0)'); then
    nod_log "could not resolve the Nod Compose project for a pre-update backup" >&2
    return 1
  fi
  if ! volumes=$(timeout --kill-after=1s 30s docker volume ls --quiet --filter "label=com.docker.compose.project=$project"); then
    nod_log "could not check Docker volumes for a pre-update backup" >&2
    return 1
  fi
  if [[ -z "$volumes" ]]; then
    return 0
  fi
  if [[ -z "$source_version" || "$source_version" != "$deployed_version" || ! -f compose.yaml ||
    ! -s source-revision || ! -f backup.sh ]]; then
    nod_log "Nod has data but its source and deployed versions cannot be matched. Finish the previous deployment or restore a backup before updating." >&2
    return 1
  fi
  nod_log "taking a pre-update backup of Nod $source_version"
  nod_track_backup nod_backup_before_update
}

nod_backup_before_update() {
  nod_start_tracked_backup
  nod_backup
}

# The watchdog sources common.sh before loading these functions.
# shellcheck disable=SC2154
nod_prepare_source() {
  local source_tree=$1 version=$2 revision=$3
  local source_version="" deployed_version="" pending_version="" previous
  [[ ! -s "$source_marker" ]] || source_version=$(<"$source_marker")
  [[ ! -s "$build_marker" ]] || deployed_version=$(<"$build_marker")
  [[ ! -s "$sync_marker" ]] || pending_version=$(<"$sync_marker")

  # An unsuccessful Compose up can still have run new database migrations.
  for previous in "$deployed_version" "$source_version" "$pending_version"; do
    if [[ -n "$previous" && "$previous" != "$version" &&
      $(printf '%s\n' "$previous" "$version" | LC_ALL=C sort -V | tail -n 1) != "$version" ]]; then
      nod_log "refusing Nod downgrade from $previous to $version. Restore a pre-update backup into a fresh project to roll back." >&2
      return 1
    fi
  done
  if [[ -n "$pending_version" && "$pending_version" != "$version" ]]; then
    nod_log "finish the interrupted Nod source sync for $pending_version before updating to $version" >&2
    return 1
  fi

  if [[ -z "$pending_version" && "$source_version" == "$version" && -f compose.yaml && -s source-revision ]]; then
    if [[ $(<source-revision) != "$revision" ]]; then
      nod_log "refusing a different source revision for installed Nod tag $version" >&2
      return 1
    fi
    return 0
  fi

  if [[ -z "$pending_version" && "$source_version" != "$version" ]]; then
    nod_backup_before_sync "$source_tree" "$source_version" "$deployed_version"
  fi
  # A retry may resume this copy after the pre-update backup has been published.
  nod_write_marker "$sync_marker" "$version"
  nod_log "syncing Nod source $version"
  # --checksum: every store file has mtime 1, so the size+mtime quick check would skip a file
  # whose content changed but not its length (an image tag, a version string).
  rsync -rlpt --checksum --chmod=u+w --delete --exclude='/deployment/self-host/.env' "$source_tree/" "$nod_dir/src/"
  # Upstream backup.sh expects a source commit even when the install has no .git directory.
  nod_write_marker "$compose_dir/source-revision" "$revision"
  nod_write_marker "$source_marker" "$version"
  rm -- "$sync_marker"
}
