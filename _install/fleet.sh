#!/usr/bin/env bash
# fleet — run the nix-darwin fleet from the workstation: host registry, sops secrets, deploys.
# The data side (TOML edits, .sops.yaml, SSH → age keys, secret payloads) is fleet_registry.py.
#
# Usage: _install/fleet.sh <command> [args]          (just/make targets have the same names)
#   host-add <name> <role> <user> [features] [computer-name] [ssh-host]
#                              append a host to nix/hosts/hosts.toml, re-render .sops.yaml
#   host-register <host> [address|age-key]
#                              ssh-keyscan the host (default: its sshHost) → age key → registry
#                              → .sops.yaml → sops updatekeys for the host's existing secrets
#   sops-config                render .sops.yaml from the registry + nix/keys/admins.age
#   secrets-init               create the admin age key if missing, add it to admins.age
#   secrets-edit <host> <group>
#                              edit nix/secrets/<host>/<group>.yaml with sops
#   nod-secrets <host> [--force]
#                              Nod's .env (setup.sh format) → nix/secrets/<host>/nod.yaml (key env)
#   tailscale-authkey <host>   auth key from stdin → nix/secrets/<host>/tailscale.yaml (key authkey)
#   fleet-key                  create ~/.ssh/id_ed25519_fleet if missing and publish its .pub
#   deploy <host> [address]    over SSH: pull the host's checkout, then sudo fleet-apply <your HEAD>
#
# Arguments may also be written key=value (name= role= user= features= computer-name=
# ssh-host= host= address= group=): `just host-add name=mini-01 role=server user=nico`.
#
# Environment: FLEET_ROOT (checkout to operate on, default: this one), SOPS_AGE_KEY_FILE
# (admin identity, default ~/.config/sops/age/keys.txt), FLEET_KEYSCAN (keyscan stand-in for
# tests). Needs Python >= 3.11; sops and age from Homebrew (brew/Brewfile.60-security) or,
# without them, `nix run nixpkgs#…`.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${FLEET_ROOT:-$SELF_DIR/..}" && pwd)"
HELPER="$SELF_DIR/fleet_registry.py"
REGISTRY="nix/hosts/hosts.toml"
# sops on macOS would otherwise look in ~/Library/Application Support/sops/age/keys.txt.
export SOPS_AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }
info() { echo "==> $*" >&2; }
usage() { awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"; }

PY=""
find_python() {
  local p
  for p in "${FLEET_PYTHON:-}" python3 python3.14 python3.13 python3.12 python3.11 \
    /opt/homebrew/bin/python3 /run/current-system/sw/bin/python3 "/etc/profiles/per-user/$(id -un)/bin/python3"; do
    if [ -z "$p" ] || ! command -v "$p" >/dev/null 2>&1; then continue; fi
    if "$p" -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
      PY="$(command -v "$p")"
      return 0
    fi
  done
  die "Python >= 3.11 not found (tomllib) — brew install python, or use a Nix-provided python3"
}

reg() { "$PY" "$HELPER" --root "$ROOT" "$@"; }

# parse_args "<key> <key>…" args… sets A_<key> (dashes → underscores). key=value arguments
# are matched by key (ignoring case, '-' and '_', so computerName= works too); the others
# fill the remaining keys in order.
A_name="" A_role="" A_user="" A_features="" A_computer_name="" A_ssh_host=""
A_host="" A_address="" A_group=""
norm_key() { printf '%s' "$1" | tr -d '_-' | tr '[:upper:]' '[:lower:]'; }
parse_args() {
  local spec="$1" k a key matched taken=" " i=0
  local positional=()
  shift
  for k in $spec; do printf -v "A_${k//-/_}" '%s' ''; done
  for a in "$@"; do
    matched=""
    case "$a" in
      *=*)
        key="$(norm_key "${a%%=*}")"
        for k in $spec; do
          if [ "$(norm_key "$k")" = "$key" ]; then
            printf -v "A_${k//-/_}" '%s' "${a#*=}"
            taken="$taken$k "
            matched=1
            break
          fi
        done
        ;;
    esac
    [ -n "$matched" ] || positional+=("$a")
  done
  for k in $spec; do
    case "$taken" in *" $k "*) continue ;; esac
    [ "$i" -lt "${#positional[@]}" ] || break
    printf -v "A_${k//-/_}" '%s' "${positional[$i]}"
    i=$((i + 1))
  done
  [ "$i" -ge "${#positional[@]}" ] || die "unexpected argument(s): ${positional[*]:$i}"
}

shell_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

local_host_name() {
  local n
  n="$(scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo mac)"
  printf '%s' "$n" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9-' '-'
}

# ── sops / age (Homebrew, else nix run) ──────────────────────────────────
NIX_BIN=""
find_nix() {
  local n
  [ -z "$NIX_BIN" ] || return 0
  for n in nix /run/current-system/sw/bin/nix /nix/var/nix/profiles/default/bin/nix; do
    if command -v "$n" >/dev/null 2>&1; then NIX_BIN="$(command -v "$n")"; return 0; fi
  done
  return 1
}
sops_run() {
  if command -v sops >/dev/null 2>&1; then
    sops "$@"
  elif find_nix; then
    "$NIX_BIN" --extra-experimental-features 'nix-command flakes' run nixpkgs#sops -- "$@"
  else
    die "sops not found — brew install sops age (brew/Brewfile.60-security)"
  fi
}
age_keygen_run() {
  if command -v age-keygen >/dev/null 2>&1; then
    age-keygen "$@"
  elif find_nix; then
    "$NIX_BIN" --extra-experimental-features 'nix-command flakes' shell nixpkgs#age --command age-keygen "$@"
  else
    die "age-keygen not found — brew install sops age (brew/Brewfile.60-security)"
  fi
}
# sops always runs from the checkout with the generated config, whatever the cwd is.
sops_in_root() { (cd "$ROOT" && sops_run --config "$ROOT/.sops.yaml" "$@"); }

# JSON plaintext on stdin → sops-encrypted YAML at <path relative to ROOT>. The plaintext only
# flows through pipes; the temp file next to the target only ever holds sops' output.
encrypt_to() {
  local rel="$1" dir tmp
  dir="$(dirname "$ROOT/$rel")"
  mkdir -p "$dir"
  tmp="$(mktemp "$dir/.$(basename "$rel").tmp.XXXXXX")"
  if sops_in_root encrypt --filename-override "$rel" --input-type json --output-type yaml > "$tmp"; then
    chmod 644 "$tmp"
    mv "$tmp" "$ROOT/$rel"
  else
    rm -f "$tmp"
    die "sops could not encrypt $rel"
  fi
}

need_host() { reg exists -- "$1"; }
need_recipients() { reg render-sops --quiet && reg recipients -- "$1" >/dev/null; }

# ── host-add ─────────────────────────────────────────────────────────────
cmd_host_add() {
  parse_args "name role user features computer-name ssh-host" "$@"
  if [ -z "$A_name" ] || [ -z "$A_role" ] || [ -z "$A_user" ]; then
    die "usage: host-add <name> <role> <user> [features] [computer-name] [ssh-host]"
  fi
  reg add --features="$A_features" --computer-name="$A_computer_name" --ssh-host="$A_ssh_host" \
    -- "$A_name" "$A_role" "$A_user"
  reg render-sops
  # The new Mac bootstraps from the branch this checkout is on (master once it is merged).
  local branch branch_arg=""
  branch="$(git -C "$ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null)" || branch=master
  if [ "$branch" != master ]; then branch_arg=" --branch $branch"; fi
  cat <<EOF

Next:
  1. git add $REGISTRY .sops.yaml && git commit -m "✨ feat(nix): add host $A_name" && git push
  2. On the new Mac, as $A_user, after the macOS setup assistant:
       curl -fsSL https://raw.githubusercontent.com/snics/dotfiles/$branch/_install/bootstrap-nix.sh | bash -s -- $A_name$branch_arg
  3. Back here: just host-register $A_name <lan-ip-or-name>
EOF
}

# ── host-register ────────────────────────────────────────────────────────
# Prints the age recipient of <target>'s ed25519 host key.
scan_host_key() {
  local target="$1" port=22 resolved scan
  local scanner=()
  if [ -n "${FLEET_KEYSCAN:-}" ]; then
    read -r -a scanner <<< "$FLEET_KEYSCAN"
  else
    command -v ssh-keyscan >/dev/null 2>&1 || die "ssh-keyscan not found"
    # ssh-keyscan ignores ~/.ssh/config: resolve HostName/Port of aliases with ssh -G.
    if resolved="$(ssh -G "$target" 2>/dev/null)"; then
      target="$(printf '%s\n' "$resolved" | awk '$1 == "hostname" { print $2; exit }')"
      port="$(printf '%s\n' "$resolved" | awk '$1 == "port" { print $2; exit }')"
    fi
    scanner=(ssh-keyscan -T 10 -p "${port:-22}")
  fi
  info "Scanning the ed25519 SSH host key of $target"
  scan="$("${scanner[@]}" -t ed25519 "$target" 2>/dev/null || true)"
  [ -n "$scan" ] || die "no SSH answer from $target — is the host up, reachable and bootstrapped (sshd on)?"
  printf '%s\n' "$scan" | reg age-from-ssh --one - || die "no usable ed25519 host key from $target"
}

update_keys() {
  local host="$1" f rel n=0
  for f in "$ROOT/nix/secrets/$host"/*.yaml; do
    [ -f "$f" ] || continue
    rel="${f#"$ROOT"/}"
    info "sops updatekeys $rel"
    sops_in_root updatekeys -y "$rel" ||
      die "sops updatekeys failed for $rel (admin key at $SOPS_AGE_KEY_FILE?) — registry and .sops.yaml are updated; re-run this command"
    n=$((n + 1))
  done
  [ "$n" -gt 0 ] || info "No secrets for $host yet — nothing to re-encrypt"
}

cmd_host_register() {
  parse_args "host address" "$@"
  local host="$A_host" address="$A_address" age
  [ -n "$host" ] || die "usage: host-register <host> [address|age-key]"
  need_host "$host"
  case "$address" in
    age1*)
      reg check-age -- "$address"
      age="$address"
      info "Using the given age key for $host"
      ;;
    *)
      [ -n "$address" ] || address="$(reg get -- "$host" sshHost)"
      age="$(scan_host_key "$address")"
      ;;
  esac
  reg set-age -- "$host" "$age"
  reg render-sops
  update_keys "$host"
  local paths="$REGISTRY .sops.yaml"
  if [ -d "$ROOT/nix/secrets/$host" ]; then paths="$paths nix/secrets/$host"; fi
  cat <<EOF

Host age key of $host: $age
Compare it with the key bootstrap-nix.sh printed on $host. A different key means the scan
reached another machine (wrong address, or someone in the middle): fix that and run again.

Next: git add $paths && git commit && git push, then just deploy $host
EOF
}

# ── sops-config / secrets ────────────────────────────────────────────────
cmd_sops_config() {
  [ $# -eq 0 ] || die "usage: sops-config"
  reg render-sops
}

has_secrets() {
  local f
  for f in "$ROOT"/nix/secrets/*/*.yaml; do [ -f "$f" ] && return 0; done
  return 1
}

cmd_secrets_init() {
  [ $# -eq 0 ] || die "usage: secrets-init"
  local key="$SOPS_AGE_KEY_FILE" dir created=0 pubs pub lhn
  dir="$(dirname "$key")"
  lhn="$(local_host_name)"
  if [ -f "$key" ]; then
    info "Admin age key exists: $key (kept)"
  else
    if [ ! -d "$dir" ]; then mkdir -p "$dir"; chmod 700 "$dir"; fi
    info "Creating the admin age key: $key"
    (umask 077 && age_keygen_run -o "$key")
    chmod 600 "$key"
    created=1
  fi
  pubs="$(age_keygen_run -y "$key")" || die "cannot read the public key of $key"
  pub="${pubs%%$'\n'*}"
  [ -n "$pub" ] || die "no identity in $key"
  [ "$pub" = "$pubs" ] || info "$key holds several identities — using the first: $pub"
  reg add-admin --comment="$(id -un)@$lhn $(date +%Y-%m-%d)" -- "$pub"
  reg render-sops
  if [ "$created" -eq 1 ]; then
    cat >&2 <<EOF

!!! ───────────────────────────────────────────────────────────────────────────
!!!  NEW ADMIN KEY — store the private key in 1Password now:
!!!      $key
!!!  e.g. op document create "$key" --title "sops age admin key ($lhn)"
!!!  Without it (or another admin key) nobody can decrypt or re-encrypt nix/secrets/.
!!!  Never commit it — only the public key goes to nix/keys/admins.age.
!!! ───────────────────────────────────────────────────────────────────────────

EOF
  else
    info "Reminder: keep a copy of $key in 1Password."
  fi
  if has_secrets; then
    warn "secrets that exist already are not encrypted to a newly added admin key: re-encrypt them" \
      "with an existing admin key (sops updatekeys, or just host-register <host> per host)"
  fi
  info "Next: git add nix/keys/admins.age .sops.yaml && git commit"
}

cmd_secrets_edit() {
  parse_args "host group" "$@"
  local host="$A_host" group="$A_group" rel made_dir=0 rc slug='^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'
  if [ -z "$host" ] || [ -z "$group" ]; then die "usage: secrets-edit <host> <group>"; fi
  need_host "$host"
  [[ "$group" =~ $slug ]] || die "invalid group '$group' — a name like tailscale or nod"
  need_recipients "$host"
  rel="nix/secrets/$host/$group.yaml"
  if [ ! -d "$ROOT/nix/secrets/$host" ]; then mkdir -p "$ROOT/nix/secrets/$host"; made_dir=1; fi
  set +e
  sops_in_root edit "$rel"
  rc=$?
  set -e
  if [ "$made_dir" -eq 1 ] && [ ! -e "$ROOT/$rel" ]; then rmdir "$ROOT/nix/secrets/$host" 2>/dev/null || true; fi
  case "$rc" in
    0) info "Next: git add $rel && git commit && git push, then just deploy $host" ;;
    200) info "$rel unchanged" ;; # sops: FileHasNotBeenModified
    *) die "sops edit failed for $rel (exit $rc)" ;;
  esac
}

cmd_nod_secrets() {
  local force=0 a
  local rest=()
  for a in "$@"; do
    case "$a" in
      --force | -f | force=1 | force=true | force=yes) force=1 ;;
      force= | force=0 | force=false | force=no) ;;
      *) rest+=("$a") ;;
    esac
  done
  parse_args "host" ${rest[@]+"${rest[@]}"}
  local host="$A_host" rel token="" tg_user="" extra="" json=""
  [ -n "$host" ] || die "usage: nod-secrets <host> [--force]"
  need_host "$host"
  rel="nix/secrets/$host/nod.yaml"
  if [ -e "$ROOT/$rel" ] && [ "$force" -eq 0 ]; then
    die "$rel exists — not overwriting it: a new NOD_VAULT_KEY makes Nod's saved credentials unreadable." \
      "Change values with \`just secrets-edit $host nod\`; use --force only for a fresh Nod install."
  fi
  case " $(reg get -- "$host" features) " in
    *" nod "*) ;;
    *) warn "$host has no nod feature in $REGISTRY — the secret stays unused until it has" ;;
  esac
  need_recipients "$host"
  if [ -t 0 ]; then
    printf 'Telegram bot token for Nod approvals (from @BotFather; input hidden, empty = skip): ' >&2
    IFS= read -rs token || true
    echo >&2
    if [ -n "$token" ]; then
      printf 'Telegram user ID that may talk to Nod (digits): ' >&2
      IFS= read -r tg_user || true
    fi
  fi
  if [ -n "$token" ] || [ -n "$tg_user" ]; then
    extra="TELEGRAM_BOT_TOKEN=$token"$'\n'"TELEGRAM_ALLOWED_USER_ID=$tg_user"$'\n'
  fi
  # Generated (and validated) before sops runs; the values only live in memory and pipes.
  json="$(printf '%s' "$extra" | reg nod-env --extra-stdin --json)" || exit 1
  token="" extra=""
  printf '%s\n' "$json" | encrypt_to "$rel"
  json=""
  info "Wrote $rel (sops; key env = Nod's .env with a fresh token, vault key and Postgres password)"
  info "Next: git add $rel && git commit && git push, then just deploy $host." \
    "Read NOD_AUTH_TOKEN (web/desktop sign-in) with: just secrets-edit $host nod"
}

cmd_tailscale_authkey() {
  parse_args "host" "$@"
  local host="$A_host" rel key="" json=""
  [ -n "$host" ] || die "usage: tailscale-authkey <host>   (reads the key from stdin)"
  need_host "$host"
  need_recipients "$host"
  rel="nix/secrets/$host/tailscale.yaml"
  if [ -t 0 ]; then
    printf 'Tailscale auth key for %s (tskey-…; input hidden): ' "$host" >&2
    IFS= read -rs key || true
    echo >&2
  else
    IFS= read -r key || true
  fi
  [ -n "$key" ] || die "no auth key on stdin"
  json="$(printf '%s\n' "$key" | reg secret-json --require-prefix=tskey- -- authkey)" || exit 1
  key=""
  if [ -e "$ROOT/$rel" ]; then info "Replacing $rel"; fi
  printf '%s\n' "$json" | encrypt_to "$rel"
  json=""
  info "Wrote $rel (sops; key authkey) — used once for headless enrollment on $host."
  info "Next: git add $rel && git commit && git push, then just deploy $host"
}

# ── fleet-key ────────────────────────────────────────────────────────────
cmd_fleet_key() {
  [ $# -eq 0 ] || die "usage: fleet-key"
  local key="$HOME/.ssh/id_ed25519_fleet" user lhn dest h u others=""
  user="$(id -un)"
  lhn="$(local_host_name)"
  if [ -e "$key" ]; then
    info "Keeping the existing $key"
  else
    if [ ! -d "$HOME/.ssh" ]; then mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"; fi
    info "Creating $key — choose a passphrase (ssh-agent/the macOS keychain can remember it)"
    ssh-keygen -t ed25519 -a 100 -f "$key" -C "$user@$lhn fleet"
  fi
  [ -f "$key.pub" ] || die "$key.pub is missing — recreate it: ssh-keygen -y -f $key > $key.pub"
  dest="$ROOT/nix/keys/ssh/$user/$lhn-fleet.pub"
  mkdir -p "$(dirname "$dest")"
  if [ -f "$dest" ] && cmp -s "$key.pub" "$dest"; then
    info "${dest#"$ROOT"/} is up to date"
  else
    cp "$key.pub" "$dest"
    info "Published ${dest#"$ROOT"/} — servers whose user is $user authorize it on their next switch"
  fi
  echo
  echo "Add to ~/.ssh/config:"
  echo
  # shellcheck disable=SC2088 # a literal ~ for ssh_config
  reg ssh-config '~/.ssh/id_ed25519_fleet' | sed 's/^/    /'
  for h in $(reg hosts --role server --no-vm); do
    u="$(reg get -- "$h" user)"
    [ "$u" = "$user" ] || others="$others $h($u)"
  done
  if [ -n "$others" ]; then
    info "Servers with another user:$others — copy the key to nix/keys/ssh/<that user>/ to authorize it there"
  fi
  info "Next: git add nix/keys/ssh && git commit && git push, then just deploy <host>" \
    "(password SSH logins turn off once a key for the host's user exists)"
}

# ── deploy ───────────────────────────────────────────────────────────────
# Runs on the host via `sh -c`: $1 checkout, $2 host, $3 local commit, $4 local branch.
# shellcheck disable=SC2016 # expanded on the host
DEPLOY_SCRIPT='set -e
# $1 checkout (configs), $2 host, $3 commit to deploy, $4 workstation branch
cd "$1"
# Follow the branch of the workstation (e.g. master after the feature branch is merged), so the
# configs Home Manager links from here match the system fleet-apply builds.
cur=$(git rev-parse --abbrev-ref HEAD)
if [ "$cur" != "$4" ]; then
  if git fetch --quiet origin "$4" && { git switch --quiet "$4" 2>/dev/null || git switch --quiet --track "origin/$4"; }; then
    echo "==> $1: switched from $cur to $4"
  else
    echo "WARNING: could not switch $1 from $cur to $4 — the configs it links stay on $cur" >&2
  fi
fi
if git pull --ff-only; then :; else
  echo "WARNING: could not fast-forward $1 — the configs it links stay as they are" >&2
fi
if [ "$(git rev-parse HEAD)" != "$3" ]; then
  echo "WARNING: $1 is at $(git rev-parse --short HEAD), not $(echo "$3" | cut -c1-12) ($4) — the system is switched to $3 regardless" >&2
fi
# fleet-apply (root, the only passwordless sudo command) switches to exactly this signed,
# pushed commit from a root-owned clone. It may restart tailscaled, which
# can drop this session: run it in a detached tmux session so a dropped
# connection cannot kill it, and stream its log. Log: ~/Library/Logs/fleet-deploy.log.
log="$HOME/Library/Logs/fleet-deploy.log"
status="$log.status"
mkdir -p "$HOME/Library/Logs"
rm -f "$status"
: >"$log"
tmux=$(command -v tmux || echo "/etc/profiles/per-user/$(id -un)/bin/tmux")
if "$tmux" has-session -t fleet-deploy 2>/dev/null; then
  echo "A deploy is still running on this host: tmux attach -t fleet-deploy (log: $log)" >&2
  exit 75
fi
"$tmux" new-session -d -s fleet-deploy -e "REV=$3" -e "LOG=$log" -e "STATUS=$status" \
  "sudo -n /run/current-system/sw/bin/fleet-apply \"\$REV\" >>\"\$LOG\" 2>&1; echo \$? >\"\$STATUS\""
tail -n +1 -f "$log" &
tailer=$!
while [ ! -s "$status" ]; do
  if ! "$tmux" has-session -t fleet-deploy 2>/dev/null && [ ! -s "$status" ]; then
    kill "$tailer" 2>/dev/null || true
    echo "The deploy session ended without an exit status — see $log" >&2
    exit 1
  fi
  sleep 2
done
sleep 1
kill "$tailer" 2>/dev/null || true
exit "$(cat "$status")"'

cmd_deploy() {
  parse_args "host address" "$@"
  local host="$A_host" ssh_host user path branch upstream ahead rev rc
  local ssh_opts=(-o ConnectTimeout=15)
  [ -n "$host" ] || die "usage: deploy <host>"
  need_host "$host"
  if [ "$(reg get -- "$host" vm)" = true ]; then
    die "$host is a lab VM — apply it with _test/nix-lab.sh switch $host (just lab-switch $host)"
  fi
  ssh_host="${A_address:-$(reg get -- "$host" sshHost)}"
  user="$(reg get -- "$host" user)"
  # The fleet key is not one of ssh's default identities; offer it explicitly.
  if [ -f "$HOME/.ssh/id_ed25519_fleet" ]; then ssh_opts+=(-i "$HOME/.ssh/id_ed25519_fleet"); fi
  path="$(reg get -- "$host" dotfilesPath)"
  case "$ssh_host" in -*) die "refusing sshHost '$ssh_host' (looks like an ssh option)" ;; esac
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
    die "$ROOT is not a git checkout — deploy ships pushed commits"
  branch="$(git -C "$ROOT" symbolic-ref --quiet --short HEAD)" ||
    die "detached HEAD — check out the branch $host tracks"
  upstream="$(git -C "$ROOT" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)" ||
    die "branch $branch has no upstream — $host pulls from GitHub, push it first: git push -u origin $branch"
  ahead="$(git -C "$ROOT" rev-list --count "$upstream..HEAD")"
  if [ "$ahead" -gt 0 ]; then
    echo "Unpushed commits on $branch (not on $upstream):" >&2
    git -C "$ROOT" log --oneline "$upstream..HEAD" >&2
    die "$host pulls from GitHub — push first: git push"
  fi
  if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then warn "uncommitted changes in $ROOT are not deployed"; fi
  rev="$(git -C "$ROOT" rev-parse HEAD)"
  info "Deploying $host as $user@$ssh_host ($branch at ${rev:0:12})"
  set +e
  ssh -l "$user" "${ssh_opts[@]}" "$ssh_host" \
    "sh -c $(shell_quote "$DEPLOY_SCRIPT") fleet-deploy $(shell_quote "$path") $(shell_quote "$host") $rev $(shell_quote "$branch")"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || die "deploy of $host failed (exit $rc). If the connection dropped, the switch keeps" \
    "running on $host — see ~/Library/Logs/fleet-deploy.log there. fleet-apply refuses commits that are" \
    "not pushed, not signed by a key in nix/keys/gpg/deploy-signers.asc, or not a descendant of the commit" \
    "that runs there (roll back on the host: sudo darwin-rebuild --rollback). If sudo wanted a password," \
    "the host has not applied the server role yet — run bootstrap-nix.sh on it first."
}

main() {
  local cmd="${1:-}"
  if [ -z "$cmd" ]; then usage >&2; exit 1; fi
  shift
  case "$cmd" in
    -h | --help | help) usage; return 0 ;;
  esac
  find_python
  case "$cmd" in
    host-add) cmd_host_add "$@" ;;
    host-register) cmd_host_register "$@" ;;
    sops-config) cmd_sops_config "$@" ;;
    secrets-init) cmd_secrets_init "$@" ;;
    secrets-edit) cmd_secrets_edit "$@" ;;
    nod-secrets) cmd_nod_secrets "$@" ;;
    tailscale-authkey) cmd_tailscale_authkey "$@" ;;
    fleet-key) cmd_fleet_key "$@" ;;
    deploy) cmd_deploy "$@" ;;
    *) usage >&2; die "unknown command '$cmd'" ;;
  esac
}

main "$@"
