#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=nix/features/nod/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

nightly_backup() {
  # Give a concurrent watchdog run time to finish before skipping the nightly backup.
  nod_begin -w 600
  nod_start_tracked_backup
  # The backup must use the source revision of the deployed stack.
  if [[ -e "$sync_marker" || ! -s "$source_marker" || ! -s source-revision || ! -f compose.yaml || ! -f backup.sh ]]; then
    nod_log "Nod source sync has not completed, skipping backup" >&2
    exit 1
  fi
  local version
  version=$(<"$source_marker")
  if [[ ! -f "$build_marker" || $(<"$build_marker") != "$version" ]]; then
    nod_log "waiting for Nod $version to deploy before backing up" >&2
    exit 1
  fi
  nod_wait_for_docker
  nod_backup
}

if [[ ! -s "$build_marker" ]]; then
  nod_require_secrets
fi
umask 077
nod_track_backup nightly_backup
