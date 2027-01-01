# shellcheck shell=bash
# Paths and the repository are set by deploy.nix.
# shellcheck disable=SC2154

die() {
  printf 'fleet-apply: %s\n' "$*" >&2
  exit 1
}

# Read the running generation. The system profile can point to a switch that failed activation.
active_commit() {
  local commit
  commit=$(jq -er '
    if type != "object" or (.darwinLabel | type) != "string" then error("invalid generation metadata")
    elif .configurationRevision == null then ""
    else .configurationRevision | strings
    end
  ' "$current_system/darwin-version.json") || return 1
  [[ -z "$commit" || "$commit" =~ ^[0-9a-f]{40}$ ]] || return 1
  printf '%s\n' "$commit"
}

origin_contains() {
  local refs
  [[ $(git -C "$checkout" cat-file -t "$1") == commit ]] || return 1
  refs=$(git -C "$checkout" for-each-ref --format='%(refname)' --contains="$1" refs/remotes/origin) &&
    [[ -n "$refs" ]]
}

# sudo on macOS can keep the caller's HOME. Never load the user's root Git configuration.
export HOME=/var/root GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_NO_REPLACE_OBJECTS=1
unset XDG_CONFIG_HOME GIT_DIR GIT_WORK_TREE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT

if [[ $# -ne 1 || ! "$1" =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: sudo fleet-apply <40-character commit sha>" >&2
  exit 2
fi
rev=$1
if [[ $(id -u) != 0 ]]; then
  echo "fleet-apply: run it with sudo" >&2
  exit 2
fi

# Only root may open this lock. The switch inherits the descriptor if the wrapper is killed.
umask 077
exec 9>>"$lock_path"
chmod 600 "$lock_path"
if ! flock -n 9; then
  echo "fleet-apply: another deploy is still running on this host" >&2
  exit 75
fi
umask 022

deployed=$(active_commit) ||
  die 'cannot read a clean revision from the active system. Activate a known generation with password-protected sudo.'

if [[ ! -d "$checkout/.git" ]]; then
  mkdir -p "$(dirname "$checkout")"
  git clone --quiet --no-checkout "$repo_url" "$checkout"
fi
git -C "$checkout" remote set-url origin "$repo_url"
fetch_flags=(--quiet --prune)
shallow=$(git -C "$checkout" rev-parse --is-shallow-repository)
if [[ "$shallow" == true ]]; then
  fetch_flags+=(--unshallow)
fi
git -C "$checkout" fetch "${fetch_flags[@]}" origin '+refs/heads/*:refs/remotes/origin/*' ||
  die 'could not fetch complete fleet history from origin'
[[ $(git -C "$checkout" rev-parse --is-shallow-repository) == false ]] ||
  die 'the fleet checkout is still shallow. Restore complete history before deploying.'

if [[ -n "$deployed" ]] && ! origin_contains "$deployed" 2>/dev/null; then
  die "active commit $deployed is missing from origin history. Restore that history or activate a known generation with password-protected sudo."
fi
if ! origin_contains "$rev" 2>/dev/null; then
  die "$rev is not on any branch of $repo_url. Push it first."
fi
if [[ -n "$deployed" ]]; then
  git -C "$checkout" merge-base --is-ancestor "$deployed" "$rev" ||
    die "$rev is not a descendant of active commit $deployed, or its ancestry could not be verified. Use password-protected sudo for a rollback."
fi

# Verify the signature with a keyring that holds only the deploy signers.
GNUPGHOME=$(mktemp -d)
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT
gpg --quiet --batch --import "$signers" 2>/dev/null

soon=$(($(date +%s) + 60 * 86400))
while IFS=: read -r type _ _ _ keyid _ expires _; do
  if [[ $type == pub && -n $expires && $expires -lt $soon ]]; then
    echo "WARNING: deploy signer $keyid expires on $(date -d "@$expires" +%F). Extend it" \
      "(gpg --quick-set-expire), re-export it into nix/keys/gpg/deploy-signers.asc and deploy before then." >&2
  fi
done < <(gpg --batch --with-colons --list-keys 2>/dev/null)

status=$(git -C "$checkout" -c gpg.program=gpg log -1 --format=%G? "$rev")
case "$status" in
  G | U) ;;
  *) die "$rev is not signed by a deploy signer (git %G? = $status)" ;;
esac

# A path-flake bootstrap has no revision. Its first deploy must keep this guard installed.
if [[ -z "$deployed" ]] &&
  ! git -C "$checkout" cat-file -e "$rev:nix/modules/darwin/server/fleet-apply.sh" 2>/dev/null; then
  die 'the first deploy needs a revision with the fleet ancestry guard'
fi

# A failed switch can leave a different generation in the boot profile. Reapply in that case.
if [[ "$rev" == "$deployed" && "$current_system" -ef "$system_profile" ]]; then
  echo "==> fleet-apply: $host_name is already on $rev"
  exit 0
fi

git -C "$checkout" -c advice.detachedHead=false checkout --quiet --force --detach "$rev"
echo "==> fleet-apply: switching $host_name to $rev"
if "$current_system/sw/bin/darwin-rebuild" switch \
  --flake "git+file://$checkout?dir=nix&rev=$rev#$host_name"; then
  [[ $(active_commit) == "$rev" ]] || die 'switch returned success, but the requested revision is not active'
else
  status=$?
  echo 'fleet-apply: switch failed. The next deploy will check the active generation again.' >&2
  exit "$status"
fi
