#!/usr/bin/env bash
set -euo pipefail

source_tree=$1
version=$2
revision=$3
nod_dir="$HOME/.local/share/nod"
log_dir="$HOME/Library/Logs"
marker="$nod_dir/source-version"

umask 077
mkdir -p "$nod_dir/src" "$nod_dir/env" "$log_dir"
for log in colima-default nod-up nod-backup; do
  if [[ ! -e "$log_dir/$log.log" ]]; then
    touch "$log_dir/$log.log"
  fi
done

if [[ -f "$marker" && $(<"$marker") == "$version" ]]; then
  exit 0
fi

exec 9>>"$nod_dir/.lock"
if ! flock -w 10 9; then
  printf '%s\n' 'Nod is busy. Retry activation after the current watchdog or backup run finishes.' >&2
  exit 1
fi
if [[ -f "$marker" && $(<"$marker") == "$version" ]]; then
  exit 0
fi

printf 'Syncing Nod source %s\n' "$version"
rm -f "$marker"
rsync -rlpt --chmod=u+w --delete --exclude='/deployment/self-host/.env' "$source_tree/" "$nod_dir/src/"
# Upstream backup.sh expects a source commit even when the install has no .git directory.
printf '%s\n' "$revision" > "$nod_dir/src/deployment/self-host/source-revision"
printf '%s\n' "$version" > "$marker"
