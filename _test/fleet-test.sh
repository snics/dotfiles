#!/usr/bin/env bash
# fleet-test — offline tests for the fleet tooling (_install/fleet.sh + _install/fleet_registry.py).
#
# Every case runs against a throwaway copy of the registry and keys (FLEET_ROOT). sops,
# age-keygen, ssh-keygen, ssh, scutil and ssh-keyscan (FLEET_KEYSCAN) are fakes on PATH, so
# nothing touches the network, ~/.ssh, ~/.config/sops or this checkout. Git runs with a
# private config (no hooks, no signing).
#
# Run it with the bash under test — fleet.sh is executed by the same interpreter:
#   bash _test/fleet-test.sh        # Homebrew bash (workstation)
#   /bin/bash _test/fleet-test.sh   # macOS bash 3.2 (what a fresh Mac has)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLEET="$REPO/_install/fleet.sh"
HELPER="$REPO/_install/fleet_registry.py"
SH="${BASH:-bash}"

# Public halves of throwaway ed25519 keys (the private halves were deleted right after
# ssh-keygen) and their age recipients as printed by ssh-to-age 1.3.0 from nixpkgs:
#   _test/nix-eval.sh run "nix … shell nixpkgs#ssh-to-age --command ssh-to-age -i k1.pub"
KEY1='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII6MnTmrFt8FfGXlf/FNXalX7ACFtEabhtxTAo7KRujs fleet-test-fixture-1'
AGE1='age1vapdywjkwfzv6q5n2ph4pa9gtm2q29rt0y7ds80kmc7ln8m4w48qqyly3s'
KEY2='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIASPMrUDuA4ti8kYDOCN2gdnmtVNs9f73B0JfksBjKfQ fleet-test-fixture-2'
AGE2='age1mh7eqh0ht3cg7rhfw9afzzmwh65vhsqg8u3sywl424aln07hkphs4m6w98'
KEY3='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJPRcoFoS/l1ebm+cStc1NhsHDZfXxfBuwtvjCWT4wNv fleet-test-fixture-3'
# Two more valid recipients stand in for admin keys (nothing is ever decrypted here).
ADMIN_A='age1jtzut9pggrh8r2ypvyn3ynjv6l7pjlfw08djt9zwz0vwtcrcscfqjvfv8w'
ADMIN_B='age1u6yrq0yyhr0fnmqgk204h852hl6swj87qpxmwkjcjm9pszyw5egspfkj4v'

PY=""
for p in python3 python3.14 python3.13 python3.12 python3.11 /opt/homebrew/bin/python3; do
  if command -v "$p" >/dev/null 2>&1 && "$p" -c 'import tomllib' 2>/dev/null; then
    PY="$(command -v "$p")"
    break
  fi
done
[ -n "$PY" ] || { echo "ERROR: Python >= 3.11 (tomllib) required" >&2; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/fleet-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd)" # fleet.sh normalises FLEET_ROOT the same way (no // from TMPDIR)
mkdir -p "$TMP/bin" "$TMP/logs"
export FAKE_LOG_DIR="$TMP/logs"

# ── Fakes ────────────────────────────────────────────────────────────────
cat > "$TMP/bin/sops" <<'EOF'
#!/usr/bin/env bash
# fake sops: log argv; `encrypt` passes the plaintext through, `edit` creates the file.
printf '%s\n' "$*" >> "$FAKE_LOG_DIR/sops.log"
sub=""
for a in "$@"; do case "$a" in encrypt|edit|updatekeys) sub="$a"; break ;; esac; done
for last in "$@"; do :; done
case "$sub" in
  encrypt) cat ;;
  edit) if [ -e "$last" ]; then exit 200; fi # like sops: 200 = file not modified
        printf 'hello: world\n' > "$last" ;;
  updatekeys) : ;;
  *) echo "fake sops: unsupported: $*" >&2; exit 2 ;;
esac
EOF
cat > "$TMP/bin/fake-keyscan" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG_DIR/keyscan.log"
cat "$FAKE_KEYSCAN_FILE"
EOF
cat > "$TMP/bin/age-keygen" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG_DIR/age-keygen.log"
case "${1:-}" in
  -o) umask 077
      printf '# created: 2026-11-27T00:00:00Z\n# public key: %s\nAGE-SECRET-KEY-1FAKE\n' "$FAKE_AGE_PUBLIC" > "$2"
      echo "Public key: $FAKE_AGE_PUBLIC" >&2 ;;
  -y) sed -n 's/^# public key: //p' "$2" ;;
  *) exit 2 ;;
esac
EOF
cat > "$TMP/bin/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG_DIR/ssh-keygen.log"
f=""
while [ $# -gt 0 ]; do case "$1" in -f) f="$2"; shift 2 ;; *) shift ;; esac; done
[ -n "$f" ] || exit 2
printf 'FAKE PRIVATE KEY\n' > "$f"
chmod 600 "$f"
printf '%s\n' "$FAKE_SSH_PUB" > "$f.pub"
EOF
cat > "$TMP/bin/ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG_DIR/ssh.log"
if [ "${1:-}" = "-G" ]; then printf 'hostname %s\nport 22\n' "${2:-}"; fi
exit 0
EOF
# bootstrap-nix.sh must never get this far in a test; fail loudly if it does.
cat > "$TMP/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG_DIR/sudo.log"
echo "fake sudo: refusing $*" >&2
exit 1
EOF
cat > "$TMP/fake-nix" <<'EOF'
#!/usr/bin/env bash
# fake nix for bootstrap-nix.sh's evaluate_host: answers `eval --raw <flake>#lib.hosts.<h>.<attr>`
# and whether <flake>#lib.hosts has a host (FAKE_REGISTERED, default lab-mini).
for a in "$@"; do case "$a" in *"#lib.hosts."*) attr="${a##*.}" ;; *"#lib.hosts") attr=registry ;; esac; done
case "${attr:-}" in
  registry) case "$*" in *"hasAttr \"${FAKE_REGISTERED:-lab-mini}\""*) printf yes ;; *) printf no ;; esac ;;
  channel) printf '%s' "${FAKE_CHANNEL:-stable}" ;;
  role) printf 'server' ;;
  user) printf '%s' "${FAKE_USER:-$(id -un)}" ;;
  features) printf 't3-server nod' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TMP/fake-nix"
cat > "$TMP/bin/scutil" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = "--get LocalHostName" ]; then echo "Test-Mac"; exit 0; fi
exit 1
EOF
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
export FLEET_KEYSCAN="$TMP/bin/fake-keyscan" FAKE_KEYSCAN_FILE="$TMP/keyscan.out"
export FAKE_AGE_PUBLIC="$ADMIN_A" FAKE_SSH_PUB="$KEY3"
export SOPS_AGE_KEY_FILE="$TMP/sops/age/keys.txt"

export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = fleet-test\n\temail = fleet-test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n' > "$GIT_CONFIG_GLOBAL"

# ── Harness ──────────────────────────────────────────────────────────────
PASS=0 FAIL=0 OUT="" RC=0 ROOT=""

new_root() {
  ROOT="$TMP/root.$1"
  rm -rf "$ROOT" "${FAKE_LOG_DIR:?}"/*
  mkdir -p "$ROOT/nix/hosts" "$ROOT/nix/keys/ssh" "$ROOT/nix/features"
  local f
  for f in t3-server nod ai-browser; do : > "$ROOT/nix/features/$f.nix"; done
  : > "$ROOT/nix/keys/ssh/.gitkeep"
  printf '# Admin age recipients (test fixture)\n' > "$ROOT/nix/keys/admins.age"
  cat > "$ROOT/nix/hosts/hosts.toml" <<'EOF'
# Host registry — test fixture with the structure of nix/hosts/hosts.toml.
# Comments like this one must survive every edit.

[pikachu]
role = "workstation"
user = "nico"
computerName = "Pikachu"

# Tart lab VM — this comment sits above its table.
[lab-mini]
role = "server"
user = "admin"  # trailing comment
vm = true
features = [
  "t3-server",
  "nod",
]
EOF
  cp "$ROOT/nix/hosts/hosts.toml" "$TMP/hosts.orig"
}

fleet() { FLEET_ROOT="$ROOT" "$SH" "$FLEET" "$@"; }
helper() { "$PY" "$HELPER" --root "$ROOT" "$@"; }

run() { set +e; OUT="$("$@" 2>&1 </dev/null)"; RC=$?; set -e; }
run_in() { local input="$1"; shift; set +e; OUT="$(printf '%s' "$input" | "$@" 2>&1)"; RC=$?; set -e; }

pass() { PASS=$((PASS + 1)); echo "  OK    $1"; }
fail() {
  FAIL=$((FAIL + 1)); echo "  FAIL  $1"
  if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/        | /'; fi
}
t_rc0() { if [ "$RC" -eq 0 ]; then pass "$1"; else fail "$1 (exit $RC)" "$OUT"; fi; }
t_rc1() { if [ "$RC" -ne 0 ]; then pass "$1"; else fail "$1 (unexpected success)" "$OUT"; fi; }
t_out() { case "$OUT" in *"$2"*) pass "$1" ;; *) fail "$1 (output lacks '$2')" "$OUT" ;; esac; }
t_no_out() { case "$OUT" in *"$2"*) fail "$1 (output has '$2')" "$OUT" ;; *) pass "$1" ;; esac; }
t_eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected: $2"$'\n'"actual:   $3"; fi; }
t_true() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }
t_not_in() { case "$2" in *"$3"*) fail "$1" "$2" ;; *) pass "$1" ;; esac; }
t_grep() { if grep -qF -- "$3" "$2" 2>/dev/null; then pass "$1"; else fail "$1 ('$3' not in ${2#"$TMP"/})"; fi; }
t_no_grep() { if grep -qF -- "$3" "$2" 2>/dev/null; then fail "$1 ('$3' in ${2#"$TMP"/})"; else pass "$1"; fi; }
section() { echo "── $1"; }

# JSON of a host table (or one key of it) from a TOML file.
toml_json() {
  "$PY" - "$@" <<'EOF'
import json, sys, tomllib
with open(sys.argv[1], "rb") as f:
    data = tomllib.load(f)
value = data.get(sys.argv[2])
if len(sys.argv) > 3 and value is not None:
    value = value.get(sys.argv[3])
print(json.dumps(value, sort_keys=True))
EOF
}
# The registry minus its age lines must equal the fixture: comments and other keys untouched.
registry_preserved() { grep -v '^age = ' "$ROOT/nix/hosts/hosts.toml" | cmp -s - "$TMP/hosts.orig"; }
unchanged() { cmp -s "$ROOT/nix/hosts/hosts.toml" "$TMP/hosts.orig"; }
# age recipients of one host's creation rule in .sops.yaml, in order.
rule_keys() {
  awk -v h="$1" '
    /^  - path_regex:/ { inrule = (index($0, "nix/secrets/" h "/") > 0); next }
    inrule { for (i = 1; i <= NF; i++) if ($i ~ /^age1/) printf "%s ", $i }
  ' "$ROOT/.sops.yaml" | sed 's/ $//'
}
nod_env() { "$PY" -c 'import json, sys; print(json.load(open(sys.argv[1]))["env"], end="")' "$1"; }
env_value() { printf '%s\n' "$1" | sed -n "s/^$2=//p"; }

# ── Usage ────────────────────────────────────────────────────────────────
section "usage"
new_root usage
run fleet
t_rc1 "no command → usage + non-zero exit"
t_out "usage lists host-register" "host-register"
run fleet no-such-command
t_rc1 "unknown command is rejected"

# ── host-add ─────────────────────────────────────────────────────────────
section "host-add"
new_root add
run fleet host-add mini-01 server nico "t3-server nod" "Mac mini 01" mini-01.example
t_rc0 "adds a server with features, computer name and sshHost"
t_eq "role" '"server"' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-01 role)"
t_eq "user" '"nico"' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-01 user)"
t_eq "features" '["t3-server", "nod"]' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-01 features)"
t_eq "computerName" '"Mac mini 01"' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-01 computerName)"
t_eq "sshHost" '"mini-01.example"' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-01 sshHost)"
t_true "existing text (comments included) is kept byte-for-byte as a prefix" \
  cmp -s "$TMP/hosts.orig" <(head -c "$(wc -c < "$TMP/hosts.orig")" "$ROOT/nix/hosts/hosts.toml")
t_grep ".sops.yaml gets a rule for the new host" "$ROOT/.sops.yaml" 'nix/secrets/mini-01/[^/]+\.yaml$'
t_out "warns that the server would keep password SSH" "password"
t_out "points to fleet-key" "fleet-key"

run fleet host-add name=mini-02 role=server user=admin features=nod
t_rc0 "key=value arguments work (just host-add name=… role=… user=…)"
t_eq "key=value features" '["nod"]' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-02 features)"
t_eq "computerName omitted when not given" 'null' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-02 computerName)"

run fleet host-add mini-03 server nico "t3-server, ai-browser"
t_rc0 "comma-separated features"
t_eq "comma-separated features parsed" '["t3-server", "ai-browser"]' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-03 features)"

mkdir -p "$ROOT/nix/keys/ssh/nico" && printf '%s\n' "$KEY3" > "$ROOT/nix/keys/ssh/nico/test.pub"
run fleet host-add mini-04 server nico
t_rc0 "adds a server whose user has an authorized key"
t_no_out "no password-SSH warning when nix/keys/ssh/<user>/*.pub exists" "fleet-key"

run fleet host-add mini-05 server nico "" 'Nico "Mini" \ 5'
t_rc0 "computer name with quotes and a backslash"
t_eq "computer name round-trips through TOML escaping" '"Nico \"Mini\" \\ 5"' "$(toml_json "$ROOT/nix/hosts/hosts.toml" mini-05 computerName)"

run fleet host-add "$(printf '%063d' 0 | tr 0 a)" workstation nico
t_rc0 "63-character name is valid"

new_root add-invalid
for bad in Mini-01 -mini mini- mini_01 mini.01 "mini 01" "$(printf '%064d' 0 | tr 0 a)"; do
  run fleet host-add "$bad" server nico
  t_rc1 "rejects invalid name '$bad'"
done
t_true "registry unchanged after invalid names" unchanged
run fleet host-add pikachu workstation nico
t_rc1 "rejects a duplicate host"
t_out "duplicate is named" "already"
run fleet host-add mini-09 desktop nico
t_rc1 "rejects an unknown role"
run fleet host-add mini-09 server nico "nod nope"
t_rc1 "rejects an unknown feature"
t_out "unknown feature is named" "nope"
run fleet host-add mini-09 server nico "../roles/base"
t_rc1 "rejects a feature path"
run fleet host-add mini-09 server "Nico S"
t_rc1 "rejects an invalid user name"
run fleet host-add mini-09 server nico "" "" "-oProxyCommand=evil"
t_rc1 "rejects an sshHost that looks like an ssh option"
run fleet host-add mini-09 server
t_rc1 "rejects missing arguments"
t_true "registry unchanged after all rejections" unchanged

# ── sops-config ──────────────────────────────────────────────────────────
section "sops-config"
new_root sops
run fleet sops-config
t_rc0 "renders without any recipients"
t_grep "header says generated" "$ROOT/.sops.yaml" "generated"
t_grep "header says do not edit" "$ROOT/.sops.yaml" "do not edit"
t_eq "one creation rule per host" "2" "$(grep -c '^  - path_regex:' "$ROOT/.sops.yaml")"
t_grep "path_regex format" "$ROOT/.sops.yaml" '  - path_regex: nix/secrets/lab-mini/[^/]+\.yaml$'
t_eq "no recipients yet → empty key group" "" "$(rule_keys lab-mini)"
t_grep "empty key group is explicit" "$ROOT/.sops.yaml" "- age: []"

printf '%s  # admin A (trailing comment)\n# a comment line\n\n%s\n%s\n' "$ADMIN_A" "$ADMIN_B" "$ADMIN_A" >> "$ROOT/nix/keys/admins.age"
run fleet host-register lab-mini "$AGE1"
t_rc0 "host-register with an explicit age key"
t_eq "host rule = all admins (deduplicated, in order) + host key" "$ADMIN_A $ADMIN_B $AGE1" "$(rule_keys lab-mini)"
t_eq "host without an age key gets the admins only" "$ADMIN_A $ADMIN_B" "$(rule_keys pikachu)"
cp "$ROOT/.sops.yaml" "$TMP/sops.before"
run fleet sops-config
t_rc0 "re-render succeeds"
t_out "re-render reports no change" "unchanged"
t_true "re-render is byte-identical" cmp -s "$TMP/sops.before" "$ROOT/.sops.yaml"

printf 'age1notarealkey\n' >> "$ROOT/nix/keys/admins.age"
run fleet sops-config
t_rc1 "rejects an invalid admin recipient"
t_out "names the offending line" "admins.age:"
t_true ".sops.yaml untouched after the error" cmp -s "$TMP/sops.before" "$ROOT/.sops.yaml"

# ── ed25519 → age ────────────────────────────────────────────────────────
section "ed25519 → age (fixtures cross-checked with ssh-to-age 1.3.0)"
printf '%s\n' "$KEY1" > "$TMP/key1.pub"
printf '%s\n' "$KEY2" > "$TMP/key2.pub"
t_eq "fixture 1" "$AGE1" "$("$PY" "$HELPER" age-from-ssh "$TMP/key1.pub")"
t_eq "fixture 2" "$AGE2" "$("$PY" "$HELPER" age-from-ssh "$TMP/key2.pub")"
t_eq "reads stdin" "$AGE2" "$(printf '%s\n' "$KEY2" | "$PY" "$HELPER" age-from-ssh -)"
if [ -x /usr/bin/python3 ] && ! /usr/bin/python3 -c 'import tomllib' 2>/dev/null; then
  t_eq "works on the Command Line Tools' Python ($(/usr/bin/python3 -V 2>&1)) used by bootstrap" \
    "$AGE1" "$(/usr/bin/python3 "$HELPER" age-from-ssh "$TMP/key1.pub")"
fi
printf 'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC7 rsa-key\n' > "$TMP/rsa.pub"
run "$PY" "$HELPER" age-from-ssh "$TMP/rsa.pub"
t_rc1 "rejects input without an ed25519 key"
run "$PY" "$HELPER" age-from-ssh "$TMP/nonexistent.pub"
t_rc1 "rejects a missing file"

# ── host-register ────────────────────────────────────────────────────────
section "host-register"
new_root register
printf '# lab-mini:22 SSH-2.0-OpenSSH_10.0\nlab-mini %s\n' "${KEY1% *}" > "$FAKE_KEYSCAN_FILE"
pikachu_before="$(toml_json "$ROOT/nix/hosts/hosts.toml" pikachu)"
run fleet host-register lab-mini
t_rc0 "registers from the (fake) keyscan of the default sshHost"
t_eq "age key written to the host table" "\"$AGE1\"" "$(toml_json "$ROOT/nix/hosts/hosts.toml" lab-mini age)"
t_true "comments and other keys preserved" registry_preserved
t_eq "other tables untouched" "$pikachu_before" "$(toml_json "$ROOT/nix/hosts/hosts.toml" pikachu)"
t_grep "keyscan asked for ed25519" "$FAKE_LOG_DIR/keyscan.log" "-t ed25519"
t_grep "keyscan used the default sshHost (= name)" "$FAKE_LOG_DIR/keyscan.log" "lab-mini"
t_eq ".sops.yaml rule carries the host key" "$AGE1" "$(rule_keys lab-mini)"
t_out "prints the derived age key" "$AGE1"
t_no_grep "no secrets → sops not called" "$FAKE_LOG_DIR/sops.log" "updatekeys"

printf 'mini %s\n' "${KEY2% *}" > "$FAKE_KEYSCAN_FILE"
run fleet host-register lab-mini 10.0.0.5
t_rc0 "re-register with an explicit address"
t_eq "age key replaced" "\"$AGE2\"" "$(toml_json "$ROOT/nix/hosts/hosts.toml" lab-mini age)"
t_eq "exactly one age line" "1" "$(grep -c '^age = ' "$ROOT/nix/hosts/hosts.toml")"
t_true "comments still preserved after replacement" registry_preserved
t_grep "keyscan used the given address" "$FAKE_LOG_DIR/keyscan.log" "10.0.0.5"

: > "$FAKE_LOG_DIR/keyscan.log"
run fleet host-register host=lab-mini address="$AGE1"
t_rc0 "explicit age key (key=value form)"
t_eq "explicit age key written" "\"$AGE1\"" "$(toml_json "$ROOT/nix/hosts/hosts.toml" lab-mini age)"
t_true "no keyscan for an explicit age key" test ! -s "$FAKE_LOG_DIR/keyscan.log"

cp "$ROOT/nix/hosts/hosts.toml" "$TMP/hosts.before"
run fleet host-register lab-mini age1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
t_rc1 "rejects an invalid age key"
printf '# lab-mini:22 SSH-2.0-OpenSSH_10.0\nlab-mini ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC7\n' > "$FAKE_KEYSCAN_FILE"
run fleet host-register lab-mini
t_rc1 "fails when the keyscan returns no ed25519 key"
: > "$FAKE_KEYSCAN_FILE"
run fleet host-register lab-mini
t_rc1 "fails when the host does not answer"
run fleet host-register nope-host
t_rc1 "rejects an unknown host"
t_true "registry unchanged after the failures" cmp -s "$TMP/hosts.before" "$ROOT/nix/hosts/hosts.toml"

mkdir -p "$ROOT/nix/secrets/lab-mini"
printf 'dummy: true\n' > "$ROOT/nix/secrets/lab-mini/tailscale.yaml"
printf 'lab-mini %s\n' "${KEY1% *}" > "$FAKE_KEYSCAN_FILE"
run fleet host-register lab-mini
t_rc0 "register with existing secrets"
t_grep "sops updatekeys runs for each existing secret" "$FAKE_LOG_DIR/sops.log" "updatekeys -y nix/secrets/lab-mini/tailscale.yaml"
t_grep "sops gets the generated config" "$FAKE_LOG_DIR/sops.log" "--config $ROOT/.sops.yaml"

new_root register-comment
awk -v line="age = \"$AGE1\"  # registered by hand" '{ print } /^vm = true$/ { print line }' \
  "$TMP/hosts.orig" > "$ROOT/nix/hosts/hosts.toml"
run fleet host-register lab-mini "$AGE2"
t_rc0 "replaces a hand-written age line"
t_eq "value replaced" "\"$AGE2\"" "$(toml_json "$ROOT/nix/hosts/hosts.toml" lab-mini age)"
t_grep "trailing comment on the age line kept" "$ROOT/nix/hosts/hosts.toml" "age = \"$AGE2\"  # registered by hand"

# ── nod-secrets ──────────────────────────────────────────────────────────
section "nod-secrets"
new_root nod
run fleet nod-secrets lab-mini
t_rc1 "refuses without any recipient"
t_out "points to secrets-init" "secrets-init"
t_true "no file written without recipients" test ! -e "$ROOT/nix/secrets/lab-mini/nod.yaml"

printf '%s\n' "$ADMIN_A" >> "$ROOT/nix/keys/admins.age"
run fleet nod-secrets lab-mini
t_rc0 "generates Nod's .env and encrypts it"
nod_file="$ROOT/nix/secrets/lab-mini/nod.yaml"
t_true "nix/secrets/lab-mini/nod.yaml written" test -f "$nod_file"
t_grep "sops encrypts from stdin for the target path" "$FAKE_LOG_DIR/sops.log" "--filename-override nix/secrets/lab-mini/nod.yaml"
t_grep "plaintext is JSON (single key env)" "$FAKE_LOG_DIR/sops.log" "--input-type json"
envtext="$(nod_env "$nod_file")"
token="$(env_value "$envtext" NOD_AUTH_TOKEN)"
pgpw="$(env_value "$envtext" NOD_POSTGRES_PASSWORD)"
vault="$(env_value "$envtext" NOD_VAULT_KEY)"
t_eq "COMPOSE_PROJECT_NAME is stable" "nod" "$(env_value "$envtext" COMPOSE_PROJECT_NAME)"
t_eq "PORT from .env.example" "4310" "$(env_value "$envtext" PORT)"
t_eq "NOD_BIND_ADDRESS from .env.example" "127.0.0.1" "$(env_value "$envtext" NOD_BIND_ADDRESS)"
t_eq "analytics off" "false" "$(env_value "$envtext" NOD_ANALYTICS_ENABLED)"
t_eq "server memory from .env.example" "2g" "$(env_value "$envtext" NOD_SERVER_MEMORY)"
t_eq "browser memory from .env.example" "3g" "$(env_value "$envtext" NOD_BROWSER_MEMORY)"
t_eq "workspace memory from .env.example" "2g" "$(env_value "$envtext" NOD_WORKSPACE_MEMORY)"
t_true "NOD_AUTH_TOKEN = openssl rand -hex 32" "$PY" -c 'import re, sys; sys.exit(not re.fullmatch(r"[0-9a-f]{64}", sys.argv[1]))' "$token"
t_true "NOD_POSTGRES_PASSWORD = openssl rand -hex 32" "$PY" -c 'import re, sys; sys.exit(not re.fullmatch(r"[0-9a-f]{64}", sys.argv[1]))' "$pgpw"
t_true "NOD_VAULT_KEY = openssl rand -base64 32" "$PY" -c 'import base64, sys; sys.exit(len(sys.argv[1]) != 44 or len(base64.b64decode(sys.argv[1], validate=True)) != 32)' "$vault"
t_true "token and password differ" test "$token" != "$pgpw"
t_eq "NOD_PUBLIC_URL left to runtime.env" "0" "$(printf '%s\n' "$envtext" | grep -c '^NOD_PUBLIC_URL' || true)"
t_not_in "no Telegram keys without input" "$envtext" "TELEGRAM_"
t_eq "every non-comment line is KEY=value" "" "$(printf '%s\n' "$envtext" | grep -vE '^(#.*|[A-Z_]+=[^[:space:]]+)$' || true)"

cp "$nod_file" "$TMP/nod.before"
run fleet nod-secrets lab-mini
t_rc1 "refuses to overwrite an existing nod.yaml"
t_out "explains --force" "--force"
t_true "existing nod.yaml untouched" cmp -s "$TMP/nod.before" "$nod_file"
run fleet nod-secrets lab-mini --force
t_rc0 "--force regenerates"
t_true "--force wrote new values" test "$(env_value "$(nod_env "$nod_file")" NOD_AUTH_TOKEN)" != "$token"

run_in $'TELEGRAM_BOT_TOKEN=123456:AAH-fake_token\nTELEGRAM_ALLOWED_USER_ID=424242\n' helper nod-env --extra-stdin
t_rc0 "nod-env accepts Telegram settings on stdin"
t_out "Telegram bot token included" 'TELEGRAM_BOT_TOKEN=123456:AAH-fake_token'
t_out "Telegram user ID included" 'TELEGRAM_ALLOWED_USER_ID=424242'
run_in $'TELEGRAM_BOT_TOKEN=123456:AAH-fake_token\n' helper nod-env --extra-stdin
t_rc1 "Telegram token without user ID is rejected"
run_in $'TELEGRAM_BOT_TOKEN=123456:AAH-fake_token\nTELEGRAM_ALLOWED_USER_ID=@me\n' helper nod-env --extra-stdin
t_rc1 "non-numeric Telegram user ID is rejected"

# ── tailscale-authkey ────────────────────────────────────────────────────
section "tailscale-authkey"
run_in $'tskey-auth-kTEST123-abcdef\n' fleet tailscale-authkey lab-mini
t_rc0 "stores an auth key read from stdin"
t_eq "stored as authkey" '{"authkey": "tskey-auth-kTEST123-abcdef"}' \
  "$("$PY" -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))))' "$ROOT/nix/secrets/lab-mini/tailscale.yaml")"
t_no_out "the key is not echoed" "kTEST123"
run_in $'not-a-key\n' fleet tailscale-authkey lab-mini
t_rc1 "rejects input that is not a tskey-…"
t_eq "a rejected key leaves the stored one alone" '{"authkey": "tskey-auth-kTEST123-abcdef"}' \
  "$("$PY" -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))))' "$ROOT/nix/secrets/lab-mini/tailscale.yaml")"
run_in '' fleet tailscale-authkey lab-mini
t_rc1 "rejects empty input"

# ── secrets-init ─────────────────────────────────────────────────────────
section "secrets-init"
new_root init
run fleet secrets-init
t_rc0 "creates the admin key"
t_true "key file created at SOPS_AGE_KEY_FILE" test -f "$SOPS_AGE_KEY_FILE"
t_eq "key file mode 600" "600" "$(stat -f '%Lp' "$SOPS_AGE_KEY_FILE" 2>/dev/null || stat -c '%a' "$SOPS_AGE_KEY_FILE")"
t_grep "public key appended to admins.age" "$ROOT/nix/keys/admins.age" "$ADMIN_A"
t_eq ".sops.yaml re-rendered with the admin" "$ADMIN_A" "$(rule_keys lab-mini)"
t_out "loud 1Password reminder" "1Password"
t_no_out "private key never printed" "AGE-SECRET-KEY"
run fleet secrets-init
t_rc0 "second run keeps the existing key"
t_eq "admin recipient listed once" "1" "$(grep -c "$ADMIN_A" "$ROOT/nix/keys/admins.age")"
t_eq "age-keygen -o ran once" "1" "$(grep -c '^-o ' "$FAKE_LOG_DIR/age-keygen.log")"
rm -rf "$TMP/sops"

# ── secrets-edit ─────────────────────────────────────────────────────────
section "secrets-edit"
new_root edit
printf '%s\n' "$ADMIN_A" >> "$ROOT/nix/keys/admins.age"
run fleet secrets-edit lab-mini tailscale
t_rc0 "opens sops for a new group"
t_grep "sops edit on the group file" "$FAKE_LOG_DIR/sops.log" "edit nix/secrets/lab-mini/tailscale.yaml"
t_true "secret file created" test -f "$ROOT/nix/secrets/lab-mini/tailscale.yaml"
run fleet secrets-edit lab-mini tailscale
t_rc0 "closing the editor without changes is not an error (sops exit 200)"
t_out "reports the file as unchanged" "unchanged"
run fleet secrets-edit lab-mini ../evil
t_rc1 "rejects a group that is a path"
run fleet secrets-edit nope-host tailscale
t_rc1 "rejects an unknown host"

# ── fleet-key ────────────────────────────────────────────────────────────
section "fleet-key"
new_root key
run env HOME="$TMP/home" FLEET_ROOT="$ROOT" "$SH" "$FLEET" fleet-key
t_rc0 "creates the fleet key"
t_true "\$HOME/.ssh/id_ed25519_fleet created (fake ssh-keygen)" test -f "$TMP/home/.ssh/id_ed25519_fleet"
pubdest="$ROOT/nix/keys/ssh/$(id -un)/test-mac-fleet.pub"
t_true ".pub published to nix/keys/ssh/<user>/<LocalHostName>-fleet.pub" cmp -s "$TMP/home/.ssh/id_ed25519_fleet.pub" "$pubdest"
t_out "prints an ssh config snippet" "IdentityFile ~/.ssh/id_ed25519_fleet"
t_grep "passphrase prompt is left to ssh-keygen (no -N)" "$FAKE_LOG_DIR/ssh-keygen.log" "-t ed25519"
t_no_grep "no empty passphrase" "$FAKE_LOG_DIR/ssh-keygen.log" "-N"
run env HOME="$TMP/home" FLEET_ROOT="$ROOT" "$SH" "$FLEET" fleet-key
t_rc0 "second run keeps the key"
t_eq "ssh-keygen ran once" "1" "$(grep -c -- '-t ed25519' "$FAKE_LOG_DIR/ssh-keygen.log")"

# ── deploy ───────────────────────────────────────────────────────────────
section "deploy"
new_root deploy
run fleet host-add mini-01 server nico "" "" mini-01.example
git -C "$ROOT" init -q
git -C "$ROOT" add -A
git -C "$ROOT" commit -qm "fixture"
git init -q --bare "$TMP/remote.git"
git -C "$ROOT" remote add origin "$TMP/remote.git"
git -C "$ROOT" push -q -u origin HEAD 2>/dev/null
run fleet deploy mini-01
t_rc0 "deploys a pushed checkout"
t_grep "ssh as the registry user" "$FAKE_LOG_DIR/ssh.log" "-l nico"
t_grep "ssh to the registry sshHost" "$FAKE_LOG_DIR/ssh.log" "mini-01.example"
t_grep "pulls fast-forward only" "$FAKE_LOG_DIR/ssh.log" "git pull --ff-only"
t_grep "switches via the passwordless fleet-apply" "$FAKE_LOG_DIR/ssh.log" "sudo -n /run/current-system/sw/bin/fleet-apply"
t_grep "host checkout and name passed to the remote script" "$FAKE_LOG_DIR/ssh.log" "'/Users/nico/.dotfiles' 'mini-01'"
# shellcheck disable=SC2016 # literal text of the remote script
t_grep "deploys exactly the workstation's commit" "$FAKE_LOG_DIR/ssh.log" '-e "REV=$3"'
# shellcheck disable=SC2016 # literal text of the remote script
t_grep "runs the switch detached in tmux (survives a dropped SSH session)" "$FAKE_LOG_DIR/ssh.log" 'new-session -d -s fleet-deploy'
# shellcheck disable=SC2016 # literal text of the remote script
t_grep "refuses to start a second deploy while one runs" "$FAKE_LOG_DIR/ssh.log" 'has-session -t fleet-deploy'
# shellcheck disable=SC2016 # literal text of the remote script
t_grep "follows the workstation's branch on the host" "$FAKE_LOG_DIR/ssh.log" 'git switch --quiet "$4"'
printf 'change\n' > "$ROOT/change.txt"
git -C "$ROOT" add change.txt
git -C "$ROOT" commit -qm "unpushed change"
: > "$FAKE_LOG_DIR/ssh.log"
run fleet deploy mini-01
t_rc1 "refuses with unpushed commits"
t_out "lists the unpushed commit" "unpushed change"
t_out "says what to push" "git push"
t_true "nothing sent over ssh" test ! -s "$FAKE_LOG_DIR/ssh.log"
git -C "$ROOT" checkout -q -b topic
run fleet deploy mini-01
t_rc1 "refuses a branch without upstream"
t_out "explains the missing upstream" "upstream"
run fleet deploy lab-mini
t_rc1 "refuses lab VMs"
t_out "points lab VMs to nix-lab" "nix-lab"
run fleet deploy nope-host
t_rc1 "rejects an unknown host"

# ── fleet-apply on the server ────────────────────────────────────────────
section "fleet-apply"
apply_dir="$TMP/fleet-apply"
apply_src="$apply_dir/source"
apply_remote="$apply_dir/origin.git"
mkdir -p "$apply_dir/bin" "$apply_src"
git -C "$apply_src" init -q
git -C "$apply_src" commit --allow-empty -qm 'before the ancestry guard'
legacy="$(git -C "$apply_src" rev-parse HEAD)"
guard=nix/modules/darwin/server/fleet-apply.sh
mkdir -p "$apply_src/${guard%/*}"
printf '# Guard added\n' >"$apply_src/$guard"
git -C "$apply_src" add "$guard"
git -C "$apply_src" commit -qm 'add the ancestry guard'
first="$(git -C "$apply_src" rev-parse HEAD)"
git -C "$apply_src" commit --allow-empty -qm 'descendant'
next="$(git -C "$apply_src" rev-parse HEAD)"
git -C "$apply_src" branch legacy "$legacy"
git -C "$apply_src" checkout -qb alternate "$first"
git -C "$apply_src" commit --allow-empty -qm 'different descendant of first'
alternate="$(git -C "$apply_src" rev-parse HEAD)"
git init -q --bare "$apply_remote"
git -C "$apply_src" push -q "$apply_remote" "$first:refs/heads/main" legacy alternate

export TEST_APPLY_DIR="$apply_dir" TEST_APPLY_GIT
TEST_APPLY_GIT="$(command -v git)"
cat >"$apply_dir/bin/git" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ "$HOME:$GIT_CONFIG_GLOBAL:$GIT_CONFIG_NOSYSTEM" == /var/root:/dev/null:1 ]]
if [[ "${5:-}" == log && "${7:-}" == '--format=%G?' ]]; then
  if [[ "${8:-}" == "${TEST_UNSIGNED:-}" ]]; then echo N; else echo U; fi
else
  exec "$TEST_APPLY_GIT" "$@"
fi
EOF
cat >"$apply_dir/bin/id" <<'EOF'
#!/bin/bash
[[ "$*" == -u ]] || exit 99
echo 0
EOF
cat >"$apply_dir/bin/gpg" <<'EOF'
#!/bin/bash
case "$*" in *--import*|*--list-keys*) ;; *) exit 99 ;; esac
EOF
# Use the kernel lock on the caller's descriptor without requiring a host flock binary.
{
  printf '#!%s\n' "$PY"
  cat <<'EOF'
import fcntl
import sys

assert sys.argv[1:] == ["-n", "9"]
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(1)
EOF
} >"$apply_dir/bin/flock"
cat >"$apply_dir/rebuild" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ "$1" == switch && "$2" == --flake && "$3" == "git+file://$TEST_APPLY_DIR/checkout?dir=nix&rev="*"#lab-mini" ]]
rev=${3##*&rev=}
rev=${rev%%#*}
printf '%s\n' "$rev" >>"$TEST_APPLY_DIR/switches"
# nix-darwin moves the profile before activating a generation.
printf '%s\n' "$rev" >"$TEST_APPLY_DIR/profile"
generation="$TEST_APPLY_DIR/generations/$rev"
mkdir -p "$generation/sw/bin"
ln -sf "$TEST_APPLY_DIR/rebuild" "$generation/sw/bin/darwin-rebuild"
printf '{"darwinLabel":"fixture","configurationRevision":"%s"}\n' "$rev" >"$generation/darwin-version.json"
ln -sfn "$generation" "$TEST_APPLY_DIR/system-profile"
if [[ "${TEST_SWITCH:-}" == fail ]]; then exit 19; fi
if [[ "${TEST_SWITCH:-}" == no-activation ]]; then exit 0; fi
if [[ "${TEST_SWITCH:-}" == wait ]]; then
  touch "$TEST_APPLY_DIR/switch-started"
  for ((i = 0; i < 200; i++)); do
    [[ ! -e "$TEST_APPLY_DIR/release-switch" ]] || break
    sleep 0.05
  done
  [[ -e "$TEST_APPLY_DIR/release-switch" ]] || exit 99
fi
ln -sfn "$generation" "$TEST_APPLY_DIR/current"
if [[ "${TEST_SWITCH:-}" == late-fail ]]; then exit 19; fi
EOF
chmod +x "$apply_dir/bin/"* "$apply_dir/rebuild"
mkdir -p "$apply_dir/generations/bootstrap/sw/bin"
ln -s "$apply_dir/rebuild" "$apply_dir/generations/bootstrap/sw/bin/darwin-rebuild"
printf '{"darwinLabel":"fixture"}\n' >"$apply_dir/generations/bootstrap/darwin-version.json"
ln -s "$apply_dir/generations/bootstrap" "$apply_dir/current"

fleet_apply() {
  PATH="$apply_dir/bin:$PATH" checkout="$apply_dir/checkout" current_system="$apply_dir/current" \
    system_profile="$apply_dir/system-profile" lock_path="$apply_dir/deploy.lock" \
    repo_url="file://$apply_remote" signers="$apply_dir/signers" \
    host_name=lab-mini "$SH" -euo pipefail "$REPO/$guard" "$@"
}
active_apply_rev() { jq -r '.configurationRevision' "$apply_dir/current/darwin-version.json"; }

run fleet_apply "$legacy"
t_rc1 "bootstrap refuses a revision that would lose the ancestry guard"
t_out "bootstrap refusal names the guard" "first deploy needs a revision with the fleet ancestry guard"
run fleet_apply "$first"
t_rc0 "bootstrap without a recorded commit can deploy the guarded revision"
t_eq "first deploy is recorded by the running generation" "$first" "$(active_apply_rev)"
run fleet_apply "$first"
t_rc0 "requesting the already active signed commit succeeds"
t_eq "an already active commit does not trigger a switch" "$first" "$(<"$apply_dir/switches")"

run fleet_apply "$legacy"
t_rc1 "even a pushed, signed ancestor cannot be deployed over a newer revision"
t_out "ancestor refusal names the active commit" "not a descendant of active commit $first"
run fleet_apply "$next"
t_rc1 "a descendant still needs to be pushed"
t_out "unfetched candidate is reported clearly" "Push it first"
git -C "$apply_src" push -q "$apply_remote" "$next:refs/heads/main"

TEST_UNSIGNED="$next" run fleet_apply "$next"
t_rc1 "a fast-forward still needs a deploy signature"
t_out "signature refusal is reported clearly" "not signed by a deploy signer"
TEST_SWITCH=fail run fleet_apply "$next"
t_eq "switch exit code is preserved" 19 "$RC"
t_eq "a failed switch can change the system profile" "$next" "$(<"$apply_dir/profile")"
t_eq "the active generation stays at the previous commit after failure" "$first" "$(active_apply_rev)"
t_eq "the deploy checkout already points at the failed revision" "$next" "$(git -C "$apply_dir/checkout" rev-parse HEAD)"
run fleet_apply "$first"
t_rc0 "reapplying the active commit ignores the newer failed profile and checkout"
t_eq "reapplying after a failed switch repairs the boot profile" "$first" "$(<"$apply_dir/profile")"
TEST_SWITCH=no-activation run fleet_apply "$next"
t_rc1 "a zero exit without activation is detected"
t_out "the failed activation is reported clearly" "requested revision is not active"

TEST_SWITCH="wait" fleet_apply "$next" >"$apply_dir/first-run.log" 2>&1 &
apply_pid=$!
for ((i = 0; i < 200; i++)); do
  [[ ! -e "$apply_dir/switch-started" ]] || break
  sleep 0.05
done
t_true "the first deploy reached the switch" test -e "$apply_dir/switch-started"
run fleet_apply "$alternate"
t_eq "a concurrent deploy is refused while the first switch runs" 75 "$RC"
t_eq "the lock is root-only" 0o600 "$("$PY" -c 'import os, stat, sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode)))' "$apply_dir/deploy.lock")"
touch "$apply_dir/release-switch"
t_true "the first deploy completes after releasing its switch" wait "$apply_pid"
t_eq "the descendant becomes active" "$next" "$(active_apply_rev)"
run fleet_apply "$alternate"
t_rc1 "a pushed, signed commit on a divergent branch is refused"
t_out "divergence is reported against the active commit" "not a descendant of active commit $next"

git -C "$apply_src" checkout -q main
git -C "$apply_src" commit --allow-empty -qm 'failure after setting the active generation'
latest="$(git -C "$apply_src" rev-parse HEAD)"
git -C "$apply_src" push -q "$apply_remote" "$latest:refs/heads/main"
TEST_SWITCH=late-fail run fleet_apply "$latest"
t_eq "a switch can report failure after activating the new generation" 19 "$RC"
t_eq "after a late failure the new generation is the running one" "$latest" "$(active_apply_rev)"
run fleet_apply "$next"
t_rc1 "deploy still uses the active revision after a late failure"
t_out "late failure does not permit the previous revision" "not a descendant of active commit $latest"

git -C "$apply_src" push -q --force "$apply_remote" "$first:refs/heads/main"
run fleet_apply "$alternate"
t_rc1 "removing the active commit from fetched branches fails closed"
t_out "rewritten history is reported clearly" "active commit $latest is missing from origin history"

# Simulate a password-driven rollback by moving the active generation pointer.
ln -sfn "$apply_dir/generations/$first" "$apply_dir/current"
run fleet_apply "$alternate"
t_rc0 "after rollback the next deploy uses the restored generation as its base"
t_eq "the new descendant of the rollback revision becomes active" "$alternate" "$(active_apply_rev)"

mkdir -p "$apply_dir/generations/bad"
printf '{"darwinLabel":"fixture","configurationRevision":"bad"}\n' >"$apply_dir/generations/bad/darwin-version.json"
ln -sfn "$apply_dir/generations/bad" "$apply_dir/current"
run fleet_apply "$first"
t_rc1 "malformed generation metadata is not a first deploy"
t_out "unreadable active commit calls for a password-protected recovery" "cannot read a clean revision"
missing=1111111111111111111111111111111111111111
printf '{"darwinLabel":"fixture","configurationRevision":"%s"}\n' "$missing" >"$apply_dir/generations/bad/darwin-version.json"
run fleet_apply "$first"
t_rc1 "a recorded commit absent from the clone fails closed"
t_out "the missing recorded commit is named" "active commit $missing is missing"

ln -sfn "$apply_dir/generations/$first" "$apply_dir/current"
mv "$apply_dir/checkout" "$apply_dir/full-checkout"
git clone -q --no-checkout --depth 1 --branch alternate "file://$apply_remote" "$apply_dir/checkout"
run fleet_apply "$alternate"
t_rc0 "a shallow clone is deepened before the active revision is compared"
t_eq "shallow history is filled in from origin" false "$(git -C "$apply_dir/checkout" rev-parse --is-shallow-repository)"

shallow_origin="$apply_dir/shallow-origin"
git clone -q --no-checkout --depth 1 --branch alternate "file://$apply_remote" "$shallow_origin"
mv "$apply_dir/checkout" "$apply_dir/deepened-checkout"
git clone -q --no-checkout --depth 1 --branch alternate "file://$shallow_origin" "$apply_dir/checkout"
apply_remote="$shallow_origin" run fleet_apply "$alternate"
t_rc1 "a remote with only shallow history fails closed"
t_out "incomplete origin history is reported clearly" "the fleet checkout is still shallow"

# ── bootstrap-nix.sh (nothing is installed: no main(), stubs, failing sudo) ──
section "bootstrap-nix.sh"
BOOT="$REPO/_install/bootstrap-nix.sh"
run "$SH" "$BOOT"
t_rc1 "no host → usage"
t_out "usage shown" "Usage: bootstrap-nix.sh <host>"
run "$SH" "$BOOT" --help
t_rc0 "--help"
run "$SH" "$BOOT" Bad_Name
t_rc1 "invalid host name is rejected before anything runs"
run "$SH" "$BOOT" mini-01 --bogus
t_rc1 "unknown option is rejected"
t_true "sudo never called by the argument checks" test ! -s "$FAKE_LOG_DIR/sudo.log"

# The functions without the final `main "$@" …` line, run with stubs.
sed '/^main "\$@"/d' "$BOOT" > "$TMP/boot-lib.sh"
t_eq "the library copy has no main call" "0" "$(grep -c '^main ' "$TMP/boot-lib.sh" || true)"
# shellcheck disable=SC2016 # the code runs in the child shell
boot() {
  run env HOME="$TMP/boot-home" TMPDIR="$TMP" NIX_FAKE="$TMP/fake-nix" "$SH" -c \
    'source "$1"; NIX="$NIX_FAKE"; eval "$2"' boot "$TMP/boot-lib.sh" "$1"
}
mkdir -p "$TMP/boot-home/.dotfiles/nix/hosts"
new_root boot
cp "$ROOT/nix/hosts/hosts.toml" "$TMP/boot-home/.dotfiles/nix/hosts/hosts.toml"
# Without the registry helper nothing before Nix reads TOML: the check moves to Nix's evaluation.
# shellcheck disable=SC2016 # code for the sourced library
boot 'HOST=mini-99 LOCAL=1; check_registered; echo "unknown=$REGISTRY_UNKNOWN"'
t_rc0 "without fleet_registry.py the check before Nix cannot tell (no guess by pattern)"
t_out "… says Nix checks it after the install" "Nix checks mini-99 right after the install"
t_eq "… and leaves it to evaluate_host" "unknown=1" "$(printf '%s\n' "$OUT" | tail -n 1)"
boot 'HOST=mini-99 LOCAL=1 REGISTRY_UNKNOWN=1 FLAKE=path:/x; evaluate_host'
t_rc1 "then Nix's evaluation refuses an unregistered host"
t_out "points to host-add on the workstation" "just host-add mini-99"
boot 'HOST=lab-mini LOCAL=1 REGISTRY_UNKNOWN=1 FLAKE=path:/x; evaluate_host'
t_rc0 "… and passes a registered one"
# With the registry helper in the checkout the check reads TOML, quoted table names included.
mkdir -p "$TMP/boot-home/.dotfiles/_install"
cp "$HELPER" "$TMP/boot-home/.dotfiles/_install/fleet_registry.py"
printf '\n["quoted-mini"]\nrole = "server"\nuser = "nico"\n\n[ '"'"'single-mini'"'"' ]  # comment\nrole = "server"\nuser = "nico"\n' \
  >> "$TMP/boot-home/.dotfiles/nix/hosts/hosts.toml"
for h in lab-mini quoted-mini single-mini; do
  boot "HOST=$h LOCAL=1; check_registered"
  t_rc0 "registry check through fleet_registry.py: $h"
done
boot 'HOST=mini-99 LOCAL=1; check_registered'
t_rc1 "registry check through fleet_registry.py: an unregistered host is refused"
if [ -x /usr/bin/python3 ] && ! /usr/bin/python3 -c 'import tomllib' 2>/dev/null; then
  t_true "the Command Line Tools' Python ($(/usr/bin/python3 -V 2>&1)) finds quoted tables without tomllib" \
    /usr/bin/python3 "$HELPER" --root "$TMP/boot-home/.dotfiles" exists quoted-mini
fi
# Without tomllib (blocked here, so it holds for any Python): the strict subset reader.
mkdir -p "$TMP/notoml"
echo 'raise ImportError("tomllib blocked by fleet-test")' >"$TMP/notoml/tomllib.py"
run env PYTHONPATH="$TMP/notoml" "$PY" "$HELPER" --root "$TMP/boot-home/.dotfiles" exists single-mini
t_rc0 "without tomllib: a quoted table is found"
run env PYTHONPATH="$TMP/notoml" "$PY" "$HELPER" --root "$TMP/boot-home/.dotfiles" exists mini-99
t_eq "without tomllib: an unregistered host exits 1" 1 "$RC"
cp "$TMP/boot-home/.dotfiles/nix/hosts/hosts.toml" "$TMP/hosts.subset"
printf '\n["pi\\u006bachu-2"]\nrole = "server"\nuser = "nico"\n' >>"$TMP/boot-home/.dotfiles/nix/hosts/hosts.toml"
run env PYTHONPATH="$TMP/notoml" "$PY" "$HELPER" --root "$TMP/boot-home/.dotfiles" exists pikachu-2
t_rc0 "without tomllib: an escaped table name is decoded"
printf '\n[ghost-mini]\nloginwindowText = """\n[evil-mini]\n"""\n' >>"$TMP/boot-home/.dotfiles/nix/hosts/hosts.toml"
run env PYTHONPATH="$TMP/notoml" "$PY" "$HELPER" --root "$TMP/boot-home/.dotfiles" exists evil-mini
t_eq "without tomllib: a header inside a multi-line string — cannot tell (3), no guess" 3 "$RC"
t_out "… naming the line" "hosts.toml:"
run "$PY" "$HELPER" --root "$TMP/boot-home/.dotfiles" exists evil-mini
t_eq "with tomllib: that header is no host (1)" 1 "$RC"
# bootstrap-nix.sh's check before Nix on such a registry: tomllib decides where a Python has it;
# where none has it, the check cannot tell and moves to Nix.
boot 'HOST=evil-mini LOCAL=1; check_registered'
t_rc1 "check_registered: a Python with tomllib refuses the host hidden in a string"
# shellcheck disable=SC2016 # code for the sourced library
run env PYTHONPATH="$TMP/notoml" HOME="$TMP/boot-home" TMPDIR="$TMP" NIX_FAKE="$TMP/fake-nix" "$SH" -c \
  'source "$1"; NIX="$NIX_FAKE"; eval "$2"' boot "$TMP/boot-lib.sh" \
  'HOST=evil-mini LOCAL=1 FLAKE=path:/x; check_registered; evaluate_host'
t_rc1 "check_registered without tomllib anywhere: cannot tell, then Nix refuses the host"
t_out "… after saying Nix checks it" "Nix checks evil-mini right after the install"
t_out "… pointing to host-add" "just host-add evil-mini"
cp "$TMP/hosts.subset" "$TMP/boot-home/.dotfiles/nix/hosts/hosts.toml"
run "$PY" "$REPO/_test/fleet_registry_subset_test.py"
t_rc0 "the subset reader refuses, or reads exactly like tomllib (cases + 4000 mutations)"
rm -rf "$TMP/boot-home/.dotfiles/_install"
# shellcheck disable=SC2016 # code for the sourced library
boot 'HOST=lab-mini FLAKE=path:/x; evaluate_host; echo "pkg=$REBUILD_PKG"'
t_rc0 "evaluate_host reads the registry through the flake"
t_eq "stable channel → darwin-rebuild-stable" "pkg=darwin-rebuild-stable" "$(printf '%s\n' "$OUT" | tail -n 1)"
export FAKE_CHANNEL=unstable
# shellcheck disable=SC2016 # code for the sourced library
boot 'HOST=lab-mini FLAKE=path:/x; evaluate_host; echo "pkg=$REBUILD_PKG"'
t_eq "unstable channel → darwin-rebuild" "pkg=darwin-rebuild" "$(printf '%s\n' "$OUT" | tail -n 1)"
unset FAKE_CHANNEL
export FAKE_USER=someone-else
boot 'HOST=lab-mini FLAKE=path:/x; evaluate_host'
t_rc1 "refuses when the registry user is not the current user"
t_out "names the registry user" "someone-else"
unset FAKE_USER
# shellcheck disable=SC2016 # code for the sourced library
boot 'sudo() { printf "%s\n" "error: Unexpected files in /etc, aborting activation" \
  "The following files have unrecognized content and would be overwritten:" "" "  /etc/bashrc" "  /etc/zshrc" "" \
  "Please check there is nothing critical in these files, rename them by adding .before-nix-darwin to the end, and then try again."; return 1; }
  HOST=lab-mini FLAKE=path:/x REBUILD_PKG=darwin-rebuild-stable CHANNEL=stable; switch_system'
t_rc1 "a failed switch fails the bootstrap"
t_out "unexpected /etc files get a move-aside command" "sudo mv /etc/bashrc /etc/bashrc.before-nix-darwin"
t_out "each listed file" "sudo mv /etc/zshrc /etc/zshrc.before-nix-darwin"
boot 'HOST=mini-01 ROLE=server CHANNEL=stable FEATURES="t3-server nod" HOST_AGE=age1example; next_steps'
t_rc0 "next steps print"
t_out "next: host-register" "just host-register mini-01"
t_out "next: nod-secrets for nod hosts" "just nod-secrets mini-01"
t_out "next: deploy" "just deploy mini-01"
t_out "next: auto-login on servers" "automatically log in as"
t_out "shows the age key" "age1example"

# ── this checkout ────────────────────────────────────────────────────────
section "this checkout"
run "$PY" "$HELPER" --root "$REPO" render-sops --check
t_rc0 "committed .sops.yaml matches nix/hosts/hosts.toml + nix/keys/admins.age"

echo "==> $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
