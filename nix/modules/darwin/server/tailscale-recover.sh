# shellcheck shell=bash
# Shared by postActivation and the periodic root tailscale-prefs job.
(
  service=system/com.tailscale.tailscaled
  plist=/Library/LaunchDaemons/com.tailscale.tailscaled.plist

  # A job can still print while it is shutting down.
  for _ in 1 2 3; do
    if job="$(/bin/launchctl print "$service" 2>/dev/null)" &&
      [[ "$job" =~ (^|$'\n')[[:blank:]]*state\ =\ running($'\n'|$) ]]; then
      exit 0
    fi
    /bin/sleep 0.5
  done

  # Another activation or the timer may have bootstrapped it in the meantime.
  if ! /bin/launchctl print "$service" >/dev/null 2>&1 &&
    ! /bin/launchctl bootstrap system "$plist" &&
    ! /bin/launchctl print "$service" >/dev/null 2>&1; then
    echo 'Could not bootstrap tailscaled; check its LaunchDaemon.' >&2
  fi
) || true
