# shellcheck shell=bash
status="$(timeout 5s tailscale status --json --peers=false 2>/dev/null)" || exit 0
# Without the HTTPS capability, Serve asks for interactive enablement.
jq -e '.BackendState == "Running" and (.Self.CapMap // {} | has("https"))' \
  <<<"$status" >/dev/null || exit 0

# T3 selects a port at runtime. Read only the service-owned loopback origin.
runtime="$HOME/.t3/userdata/server-runtime.json"
local_origin() {
  jq -er 'select(.serviceManaged == true) | .origin | strings
    | select(test("^http://(127\\.0\\.0\\.1|localhost|\\[::1\\]):[0-9]+$"))' "$runtime" 2>/dev/null
}
origin="$(local_origin)" || exit 0
/usr/bin/curl --fail --silent --noproxy '*' --max-time 5 "$origin/.well-known/t3/environment" \
  | jq -e '.environmentId | type == "string"' >/dev/null || exit 0

mkdir -p "$HOME/Library/Logs"
exec >>"$HOME/Library/Logs/t3-tailscale-serve.log" 2>&1

# Serve 443 for the lifetime of this process. A different listener on 443
# remains in place, and Serve on Nod's 8443 uses an independent listener.
tailscale serve --https=443 "$origin" &
serve_pid=$!
trap 'kill "$serve_pid" 2>/dev/null || true; wait "$serve_pid" 2>/dev/null || true' EXIT
trap 'exit 0' INT TERM

# Drop and recreate the route if T3 restarts on a different local port.
while kill -0 "$serve_pid" 2>/dev/null && [[ "$(local_origin)" == "$origin" ]]; do
  sleep 5
done
