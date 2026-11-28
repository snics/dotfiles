# shellcheck shell=bash
status="$(timeout --kill-after=1s 5s tailscale status --json --peers=false 2>/dev/null)" || exit 0
# Without the HTTPS capability, Serve asks for interactive enablement.
dns_name="$(jq -er '
  select(.BackendState == "Running" and (.Self.CapMap // {} | has("https")))
  | .Self.DNSName | strings | rtrimstr(".") | select(length > 0)
' <<<"$status")" || exit 0

# T3 selects a port at runtime. Read only the service-owned loopback origin.
origin="$(jq -er 'select(.serviceManaged == true) | .origin | strings
  | select(test("^http://(127\\.0\\.0\\.1|localhost|\\[::1\\]):[0-9]+\\z"))' \
  "$HOME/.t3/userdata/server-runtime.json" 2>/dev/null)" || exit 0
curl --fail --silent --noproxy '*' --max-time 5 "$origin/.well-known/t3/environment" \
  | jq -e '.environmentId | type == "string"' >/dev/null || exit 0

mkdir -p "$HOME/Library/Logs"
exec >>"$HOME/Library/Logs/t3-tailscale-serve.log" 2>&1

# T3 owns the node's HTTPS root on 443. Update only that handler in the
# persistent config, including when the service chooses a new loopback port.
if ! serve_status="$(timeout --kill-after=1s 5s tailscale serve status --json)"; then
  echo 'Could not read Tailscale Serve status.' >&2
  exit 1
fi
if ! current="$(jq -er --arg host_port "$dns_name:443" '
  if . == null then ""
  elif type == "object" then .Web[$host_port].Handlers["/"].Proxy // ""
  else error("expected a Tailscale Serve config")
  end
' <<<"$serve_status")"; then
  echo 'Could not parse Tailscale Serve status.' >&2
  exit 1
fi
[[ "${current%/}" != "$origin" ]] || exit 0

printf 'Reconciling T3 Serve on %s:443 to %s\n' "$dns_name" "$origin"
exec timeout --kill-after=1s 30s tailscale serve --bg --https=443 "$origin" </dev/null
