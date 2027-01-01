#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=nix/features/nod/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

case "$#:${1:-}" in
  0: | 1:--warn-only) ;;
  *) echo 'Usage: nod-backup-status [--warn-only]' >&2; exit 2 ;;
esac
result=0
warn() {
  printf 'WARNING: %s Check nod-backup.log and nod-up.log in ~/Library/Logs.\n' "$*" >&2
  result=1
}
if [[ -s "$nod_dir/backup-running" ]]; then
  pid=$(<"$nod_dir/backup-running")
  if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]] || ! kill -0 "$pid" 2>/dev/null; then
    warn 'A Nod backup was interrupted.'
  fi
fi
if [[ -s "$nod_dir/backup-last-result" && $(<"$nod_dir/backup-last-result") == failed ]]; then
  warn 'The last Nod backup failed.'
fi

export LC_ALL=C
shopt -s nullglob
now=$(date +%s)
latest=""
for path in "$backup_root"/*; do
  name=${path##*/}
  [[ "$name" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || continue
  timestamp=$(date -u -d "${name:0:8} ${name:9:2}:${name:11:2}:${name:13:2}" +%s 2>/dev/null) || continue
  if ((timestamp <= now)) && nod_usable_backup "$path"; then
    latest=$name
    latest_at=$timestamp
  fi
done

if [[ -n "$latest" ]]; then
  if ((now - latest_at > 48 * 3600)); then
    warn "The newest usable Nod backup ($latest) is older than 48 hours."
  elif [[ $# == 0 ]]; then
    echo "Newest usable Nod backup is $latest."
  fi
else
  since=$(stat -c %Y -- "$nod_dir/backup-watch-since" 2>/dev/null) || since=""
  if [[ -n "$since" ]] && ((now >= since && now - since <= 48 * 3600)); then
    if [[ $# == 0 && "$result" == 0 ]]; then
      echo 'The first Nod backup is due within 48 hours of setup.'
    fi
  elif [[ ! -e "$nod_dir/backup-watch-since" && ! -s "$build_marker" && ! -r "$nod_dir/env/.env" ]]; then
    if [[ $# == 0 && "$result" == 0 ]]; then
      echo 'Nod backup is waiting for configuration.'
    fi
  else
    warn 'No usable Nod backup was found.'
  fi
fi
exit "$result"
