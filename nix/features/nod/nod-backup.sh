#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=nix/features/nod/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# Give a concurrent watchdog run time to finish before skipping the nightly backup.
nod_begin -w 600
# The backup metadata must identify the deployed stack, even immediately after a source sync.
version=$(<"$nod_dir/source-version")
if [[ ! -f "$nod_dir/build-version" || $(<"$nod_dir/build-version") != "$version" ]]; then
  nod_log "waiting for Nod $version to deploy before backing up"
  exit 0
fi
nod_wait_for_docker

export LC_ALL=C
backup_root="$HOME/Backups/nod"
timestamp=$(date -u '+%Y%m%dT%H%M%SZ')
destination="$backup_root/$timestamp"
mkdir -p "$backup_root"
if [[ -e "$destination" || -L "$destination" ]]; then
  nod_log "backup destination already exists: $destination" >&2
  exit 1
fi

# Publish only complete backups. Upstream backup.sh requires a new destination.
staging=$(mktemp -d "$backup_root/.pending.XXXXXX")
trap 'rm -rf -- "$staging"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
nod_log "backing up Nod to $destination"
if ! timeout --verbose --kill-after=2m 4h /bin/sh backup.sh "$staging/backup" ||
    [[ ! -f "$staging/backup/complete" ]]; then
  nod_log "backup failed before completion" >&2
  exit 1
fi
mv -T -- "$staging/backup" "$destination"

# The UTC timestamp names sort oldest first. Only prune completed Nod backups.
shopt -s nullglob
backups=()
for path in "$backup_root"/*; do
  if [[ -d "$path" && ! -L "$path" && ${path##*/} =~ ^[0-9]{8}T[0-9]{6}Z$ &&
    -f "$path/complete" && $(<"$path/complete") == nod-self-host-backup-v1 ]]; then
    backups+=("$path")
  fi
done
for ((index = 0; index + 7 < ${#backups[@]}; index++)); do
  rm -rf -- "${backups[index]}"
done
nod_log "backup ready at $destination"
