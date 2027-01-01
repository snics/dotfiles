#!/usr/bin/env bash
# Offline update tests. A throwaway home and an allowlisted PATH isolate every command.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
python="$(command -v python3)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/update-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
bin="$tmp/bin"
home="$tmp/home"
checkout="$home/.dotfiles"
rules="$checkout/update-rules.conf"
lock="$checkout/nix/flake.lock"
log="$tmp/calls"
out="$tmp/output"
mkdir -p "$bin" "$checkout/nix" "$checkout/_install" "$checkout/zsh/functions" "$tmp/scratch"
for tool in bash zsh python3 awk sed grep dirname; do
  ln -s "$(command -v "$tool")" "$bin/$tool"
done
cp "$repo/update-rules.conf" "$rules"
cp "$repo/_install/cargo-tools.sh" "$checkout/_install/"
printf '%s\n' tiny-crate >"$checkout/_install/cargo-tools.list"
printf '%s\n' '{}' >"$checkout/nix/flake.nix"
cat >"$tmp/original-lock" <<'JSON'
{
  "root": "root",
  "nodes": {
    "root": {"inputs": {"nixpkgs": "pkgs", "home-manager": "hm"}},
    "pkgs": {"locked": {"rev": "pkgs-old"}},
    "hm": {"locked": {"rev": "hm-old"}}
  }
}
JSON
cp "$tmp/original-lock" "$lock"
cat >"$checkout/zsh/functions/mkdock.zsh" <<'ZSH'
_mkdock() {
  false
  print -r -- 'Dock would have claimed success'
}
ZSH

cat >"$tmp/fake" <<'PY'
#!/usr/bin/env python3
import json
import os
from pathlib import Path
import re
import sys
import time

tool = Path(sys.argv[0]).name
args = sys.argv[1:]
home = Path(os.environ["HOME"])
tmp = Path(os.environ["FAKE_ROOT"])
lock = home / ".dotfiles/nix/flake.lock"
with (tmp / "calls").open("a") as calls:
    print(tool, *args, file=calls)

def fixture(name):
    return os.environ.get(f"FAKE_{name}", "")

def waiting(stage):
    if fixture("INTERRUPT") == stage:
        print(f"Interrupt in {stage}", file=sys.stderr, flush=True)
        while True:
            time.sleep(0.1)

def brew_row(name, installed, current, pinned=False):
    return {"name": name, "installed_versions": [installed], "current_version": current, "pinned": pinned}

if tool == "brew":
    if args == ["update"]:
        if fixture("BREW_UPDATE_FAIL"):
            sys.exit(5)
    elif args == ["cleanup"]:
        pass
    elif args[0] == "outdated":
        # Only discovery may refresh the catalogue the user reviews.
        assert ("HOMEBREW_FORCE_API_AUTO_UPDATE" in os.environ) == ("--" not in args)
        formula = "--formula" in args
        if fixture("BAD_BREW") and formula:
            sys.exit(7)
        formulae = [
            brew_row("always-hold", "1.0", "2.0"),
            brew_row("nod", "0.11.9", "0.12.0"),
            brew_row("kubectl", "1.36.0", "1.36.2"),
            brew_row("numeric", "1.9", "1.10"),
            brew_row("revision", "1.2.3_9", "1.2.3_10"),
            brew_row("branch", "0.11.1", "0.11.2"),
        ]
        if fixture("MALICIOUS"):
            formulae.append(brew_row("--force", "1", "2"))
        casks = [
            brew_row("editor", "1.2.3,98", "1.2.3,456"),
            brew_row("manual-app", "1", "2"),
            brew_row("font", "1", "latest"),
            brew_row("brew-pinned", "1", "2", pinned=True),
        ]
        if "--" in args:
            package = args[-1]
            formulae = [row for row in formulae if row["name"] == package]
            casks = [row for row in casks if row["name"] == package]
            if fixture("CHANGED_OFFER") == package:
                for row in formulae + casks:
                    row["current_version"] = "99.0"
            if fixture("ALREADY_INSTALLED") == package:
                formulae = []
                casks = []
        print(json.dumps({"formulae": formulae if formula else [], "casks": [] if formula else casks}))
    elif args[0] == "info":
        print(json.dumps({"casks": [
            {"token": name, "artifacts": [{"installer": [{"manual": "App"}]}] if name == "manual-app" else []}
            for name in args[args.index("--") + 1:]
        ]}))
    elif args[0] == "deps":
        if args[-1] == "numeric" and fixture("BREW_DEP"):
            print(fixture("BREW_DEP"))
    elif args[0] == "upgrade":
        assert args[-2] == "--" and "--no-ask" in args
        if args[-1] == fixture("BREW_FAIL"):
            sys.exit(6)
    elif args == ["list", "--formula", "--versions", "--", "numeric"]:
        print("numeric 1.10")
    else:
        sys.exit(f"unexpected brew arguments: {args}")
elif tool == "mas":
    if args == ["outdated", "--help"]:
        print("Usage: mas outdated " + ("[--inaccurate] [--json]" if fixture("MAS_JSON") else ""))
    elif args == ["outdated", "--inaccurate", "--json"]:
        print(json.dumps({"adamID": 12345, "name": "Example Writer (Beta)", "version": "2.0", "newVersion": "2.1"}))
    elif args == ["outdated"]:
        print("12345   Example Writer   (2.0 -> 2.1)")
    else:
        assert args == ["upgrade", "--", "12345"]
        if "mas" in fixture("FAIL").split():
            sys.exit(6)
elif tool == "cargo":
    if args == ["install", "--list"]:
        print("tiny-crate v1.9.0:\n    tiny-crate")
    elif args == ["binstall", "-V"]:
        sys.exit(1)
    else:
        assert args == ["install", "--locked", "--version", "1.10.0", "tiny-crate"]
elif tool == "curl":
    assert args[-1] == "https://index.crates.io/ti/ny/tiny-crate"
    for version, yanked in [("1.9.0", False), ("1.10.0", False), ("2.0.0", True), ("3.0.0-alpha", False)]:
        print(json.dumps({"vers": version, "yanked": yanked}))
elif tool == "fzf":
    assert "--multi" in args
    lines = sys.stdin.read().splitlines()
    initial = next((arg for arg in args if arg.startswith("start:")), "")
    selected = {int(index) for index in re.findall(r"pos\(([0-9]+)\)\+select", initial)}
    for index, line in enumerate(lines, 1):
        for label in fixture("TOGGLE").split(",") if fixture("TOGGLE") else []:
            if label in line:
                selected.symmetric_difference_update({index})
    if not selected:
        sys.exit(130)
    for index in sorted(selected):
        print(lines[index - 1])
elif tool == "scutil":
    print("testhost")
elif tool == "nix":
    args = args[2:]
    if args[0] == "eval":
        assert args[-1].endswith("#darwinConfigurations")
        print("yes")
    elif args[:2] == ["flake", "update"]:
        path = Path(args[args.index("--flake") + 1].removeprefix("path:")) / "flake.lock"
        assert path != lock and lock.read_bytes() == (tmp / "original-lock").read_bytes()
        if fixture("LOCK_FAIL"):
            sys.exit(7)
        data = json.loads(path.read_text())
        for name in args[args.index("--") + 1:]:
            node = data["nodes"]["root"]["inputs"][name]
            data["nodes"][node]["locked"]["rev"] = f"{node}-new"
        path.write_text(json.dumps(data))
    elif args[0] == "build":
        assert lock.read_bytes() == (tmp / "original-lock").read_bytes()
        candidate = Path(args[args.index("--reference-lock-file") + 1])
        assert candidate != lock and "--no-write-lock-file" in args
        (tmp / "build-lock").write_bytes(candidate.read_bytes())
        waiting("build")
        if fixture("BUILD_FAIL"):
            sys.exit(12)
        print("/nix/store/" + "a" * 32 + "-darwin-system-testhost")
    elif args[:2] == ["store", "diff-closures"]:
        print("kubectl: 1.36.0 -> 1.36.2")
    elif args[0] == "path-info":
        built = json.loads((tmp / "build-lock").read_text())
        new = args[-1] != "/run/current-system" and built["nodes"]["pkgs"]["locked"]["rev"] == "pkgs-new"
        print("/nix/store/" + "b" * 32 + "-kubectl-" + ("1.36.2" if new else "1.36.0"))
    else:
        sys.exit(f"unexpected nix arguments: {args}")
elif tool == "sudo":
    if args[0] == "-H":
        args.pop(0)
    os.execvp(args[0], args)
elif tool == "darwin-rebuild":
    assert args[:3] == ["switch", "--flake", f"{lock.parent}#testhost"]
    assert lock.read_bytes() == (tmp / "build-lock").read_bytes()
    waiting("switch")
    if fixture("SWITCH_FAIL"):
        sys.exit(13)
elif tool == "kubectl" and args == ["krew", "version"]:
    pass
elif tool in {"asdf", "claude", "kubectl", "npx", "nvim", "rustup", "softwareupdate", "zimfw"}:
    if tool in fixture("FAIL").split():
        sys.exit(5)
else:
    sys.exit(f"unexpected tool: {tool}")
PY
chmod +x "$tmp/fake"
for tool in brew mas cargo curl fzf scutil nix sudo darwin-rebuild asdf claude kubectl npx nvim rustup softwareupdate zimfw; do
  ln -s "$tmp/fake" "$bin/$tool"
done

cat >"$tmp/zrun" <<'SH'
#!/usr/bin/env bash
exec zsh -f -c '
  setopt noclobber
  _nix_homebrew() { return 1; }
  source "$FAKE_REPO/zsh/functions/update.zsh"
  _UPDATE_DARWIN_REBUILD="$FAKE_BIN/darwin-rebuild"
  "$@"
' update-test "$@"
SH
chmod +x "$tmp/zrun"

# A controlling terminal makes the tests independent of the caller's stdin.
cat >"$tmp/pty_driver.py" <<'PY'
import errno
import os
import pty
import select
import signal
import sys
import time

separator = sys.argv.index("--")
steps = [entry.split("=", 1) for entry in sys.argv[1:separator]]
command = sys.argv[separator + 1:]
pid, terminal = pty.fork()
if pid == 0:
    os.execv(command[0], command)

seen = b""
deadline = time.monotonic() + 8
position = 0
while time.monotonic() < deadline:
    if not select.select([terminal], [], [], 0.1)[0]:
        continue
    try:
        chunk = os.read(terminal, 8192)
    except OSError as error:
        if error.errno != errno.EIO:
            raise
        break
    if not chunk:
        break
    seen += chunk
    while steps:
        prompt, answer = steps[0]
        offset = seen.find(prompt.encode(), position)
        if offset < 0:
            break
        position = offset + len(prompt.encode())
        os.write(terminal, b"\x03" if answer == "^C" else answer.encode() + b"\n")
        steps.pop(0)
else:
    os.killpg(pid, signal.SIGKILL)
    print("PTY timed out", file=sys.stderr)

_, status = os.waitpid(pid, 0)
sys.stdout.buffer.write(seen.replace(b"\r\n", b"\n"))
if steps:
    print(f"Missing PTY prompts: {steps}", file=sys.stderr)
    sys.exit(124)
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status))
PY

in_env() {
  env -i HOME="$home" PATH="$bin" TMPDIR="$tmp/scratch" TERM=xterm-256color \
    FAKE_ROOT="$tmp" FAKE_REPO="$repo" FAKE_BIN="$bin" FAKE_FAIL="${FAIL:-}" \
    FAKE_BAD_BREW="${BAD_BREW:-}" FAKE_BREW_UPDATE_FAIL="${BREW_UPDATE_FAIL:-}" FAKE_BREW_DEP="${BREW_DEP:-}" FAKE_BREW_FAIL="${BREW_FAIL:-}" \
    FAKE_MALICIOUS="${MALICIOUS:-}" FAKE_CHANGED_OFFER="${CHANGED_OFFER:-}" FAKE_TOGGLE="${TOGGLE:-}" \
    FAKE_MAS_JSON="${MAS_JSON:-}" FAKE_ALREADY_INSTALLED="${ALREADY_INSTALLED:-}" \
    FAKE_BUILD_FAIL="${BUILD_FAIL:-}" FAKE_LOCK_FAIL="${LOCK_FAIL:-}" FAKE_SWITCH_FAIL="${SWITCH_FAIL:-}" \
    FAKE_INTERRUPT="${INTERRUPT:-}" "$@"
}
zrun() {
  rc=0
  : >"$log"
  in_env "$tmp/zrun" "$@" </dev/null >"$out" 2>&1 || rc=$?
}
tty_run() {
  rc=0
  : >"$log"
  in_env "$python" "$tmp/pty_driver.py" "$@" </dev/null >"$out" 2>&1 || rc=$?
}

passed=0 failed=0
check() {
  local title="$1"
  shift
  if "$@"; then
    printf '  OK    %s\n' "$title"
    passed=$((passed + 1))
  else
    printf '  FAIL  %s\n' "$title"
    cat "$out"
    failed=$((failed + 1))
  fi
}
has() { grep -Fq -- "$2" "$1"; }
lacks() { ! has "$1" "$2"; }
no_installs() { ! grep -Eq '^(brew upgrade|mas upgrade|sudo|cargo install --locked|rustup update)' "$log"; }
same_lock() { cmp -s "$tmp/original-lock" "$lock"; }
clean_scratch() { test -z "$(ls -A "$tmp/scratch")"; }

printf '\nSelection, temporary skips, and rules\n'
cat >>"$rules" <<'RULES'
brew | always-hold | never | - | Wait for CI.
brew | nod | only | 0.11.* | Keep the 0.11 line.
brew | branch | only | 0.11.* | Keep the 0.11 line.
brew | kubectl | minimum | 1.37 | Wait for the cluster.
brew | numeric | minimum | 1.9 | Support the newer API.
brew | revision | minimum | 1.2.3_9 | Keep the patched revision.
cask | editor | minimum | 1.2.3,100 | Keep the patched build.
mas | 12345 | skip | 2.1 | Exports are broken.
RULES
cp "$rules" "$tmp/held-rules"
TOGGLE="brew    numeric,brew    nod" tty_run 'Install 4 selected update(s)?=y' -- "$tmp/zrun" update brew mas
check "fzf selection succeeds" test "$rc" = 0
check "fzf preselects allowed candidates" has "$log" 'start:pos(4)+select+pos(5)+select+pos(6)+select+pos(7)+select+first'
check "a deselected update is skipped" lacks "$log" 'upgrade --no-ask --formula -- numeric'
check "a selected hold can run once" has "$log" 'upgrade --no-ask --formula -- nod'
check "an unopened hold remains held" has "$out" 'never (Wait for CI.)'
check "selection does not edit the rules" cmp -s "$rules" "$tmp/held-rules"
zrun update -y brew mas
check "-y succeeds without a TTY" test "$rc" = 0
check "-y never prompts" lacks "$out" '[y/N]'
check "the once-skipped update returns on the next run" has "$log" 'upgrade --no-ask --formula -- numeric'
check "numeric components compare as numbers" has "$out" '1.9 -> 1.10'
check "the held override lasts one run" lacks "$log" 'upgrade --no-ask --formula -- nod'
check "minimum holds the older kubectl candidate" has "$out" 'minimum 1.37 (Wait for the cluster.)'
check "a matching 0.11.* release is eligible" has "$log" 'upgrade --no-ask --formula -- branch'
check "Brew revisions compare as numbers" has "$log" 'upgrade --no-ask --formula -- revision'
check "cask build numbers compare as numbers" has "$log" 'upgrade --no-ask --cask --greedy-auto-updates -- editor'
check "an exact version hold skips the App Store app" has "$out" 'skip 2.1 (Exports are broken.)'
check "a native Homebrew pin stays put" lacks "$log" 'upgrade --no-ask --cask --greedy-auto-updates -- brew-pinned'
check "a manual installer stays put" lacks "$log" 'upgrade --no-ask --cask --greedy-auto-updates -- manual-app'
check "version :latest casks stay out of the list" lacks "$out" 'cask    font'

printf '\nRead-only use and fault isolation\n'
zrun outdated brew mas rust nix -d
check "outdated uses the combined candidate list" test "$rc" = 0
check "listing includes the Cargo release even with yanked and prerelease versions" has "$out" '1.9.0 -> 1.10.0'
check "listing includes both Nix inputs" has "$out" 'home-manager  hm-old -> hm-new'
check "listing has no installs" no_installs
check "listing does not build the Nix configuration" lacks "$log" 'build --no-link'
check "listing leaves flake.lock byte-identical" same_lock
check "listing removes its scratch files" clean_scratch
check "listing leaves the rules byte-identical" cmp -s "$rules" "$tmp/held-rules"
check "listing writes no switch state" test ! -e "$home/.local"
MAS_JSON=1 zrun update --list mas
check "modern mas uses read-only JSON discovery" has "$log" 'mas outdated --inaccurate --json'
check "App Store rules match IDs even when the display name changes" has "$out" 'skip 2.1 (Exports are broken.)'
check "mas JSON preserves parentheses in the display name" has "$out" 'Example Writer (Beta)  2.0 -> 2.1'
printf '%s\n' 'any | bad | minimum | 1.x | Invalid rule' >>"$rules"
zrun update -y brew mas
check "invalid rules fail the run" test "$rc" = 1
check "invalid rules name their file and line" has "$out" 'update-rules.conf:'
check "invalid rules stop before calling package tools" test ! -s "$log"
cp "$repo/update-rules.conf" "$rules"
zrun update help
check "help opens without calling npx or any source" test ! -s "$log"
zrun update -y brew
check "brew refreshes itself and its taps before listing" test "$(grep -m1 '^brew ' "$log")" = 'brew update'
check "brew cleans up once after the last upgrade" test "$(grep '^brew ' "$log" | tail -n1) $(grep -c '^brew cleanup' "$log")" = 'brew cleanup 1'
zrun update --list brew
check "listing leaves Homebrew itself alone" lacks "$log" 'brew update'
BREW_UPDATE_FAIL=1 zrun update -y brew
check "a failed brew update is reported and the rest still runs" has "$out" 'failed  brew update (brew update exited 5)'
check "… with a failing exit status" test "$rc" = 1
BAD_BREW=1 zrun update -y brew mas
check "a failing source returns a nonzero status" test "$rc" = 1
check "the summary preserves the source's exit code" has "$out" 'brew outdated --formula exited 7'
check "a failing source does not hide App Store updates" has "$log" 'mas upgrade -- 12345'
check "a failed brew formula list still shows the cask list" has "$out" '1.2.3,98 -> 1.2.3,456'
BREW_FAIL=numeric zrun update -y brew mas
check "a failing upgrade reports the package and exit code" has "$out" 'failed  brew numeric (brew upgrade --no-ask exited 6)'
check "other selected items still upgrade" has "$log" 'mas upgrade -- 12345'
CHANGED_OFFER=numeric zrun update -y brew
check "an offer which changed after listing fails the item" has "$out" "Homebrew's offer changed"
check "a changed offer is never upgraded" lacks "$log" 'upgrade --no-ask --formula -- numeric'
ALREADY_INSTALLED=numeric zrun update -y brew
check "a selected formula installed as a dependency is reported as current" has "$out" 'skipped brew numeric (Already at 1.10)'
check "an already installed version does not fail the run" test "$rc" = 0
MALICIOUS=1 zrun update -y brew mas
check "an unsafe package argument is rejected before use" lacks "$log" 'upgrade --no-ask --formula -- --force'
check "an unsafe formula cannot hide the App Store source" has "$log" 'mas upgrade -- 12345'
zrun update -y plugins
check "a missing marketplace file fails the Claude plugins target" test "$rc" = 1
check "the failure names the missing marketplace file" has "$out" 'Claude marketplace file missing'
FAIL='rustup asdf nvim kubectl softwareupdate zimfw' zrun update -y rust asdf nvim krew system zsh -d
check "an aggregate tool's errors reach the summary" has "$out" '7 failed'
check "the Cargo crate upgrades independently of rustup" has "$log" 'cargo install --locked --version 1.10.0 tiny-crate'
check "Dock exits at its own failure" lacks "$out" 'Dock would have claimed success'
cp "$tmp/held-rules" "$rules"
BREW_DEP=always-hold zrun update -y brew
check "a selected formula cannot pull an unselected outdated dependency" has "$out" 'unselected dependencies (always-hold)'
check "a blocked dependency prevents the parent formula upgrade" lacks "$log" 'upgrade --no-ask --formula -- numeric'

printf '\nTerminal fallback and server policy\n'
zrun update mas
check "an interactive request without a terminal fails clearly" test "$rc" = 1
check "the non-TTY error explains both alternatives" has "$out" 'Use update --list or update -y.'
check "no TTY is rejected before discovering updates" test ! -s "$log"
mv "$bin/fzf" "$tmp/fzf"
tty_run 'numbers to toggle=1' 'Install 1 selected update(s)?=yes' -- "$tmp/zrun" update mas
check "the numbered fallback can select an App Store hold" test "$rc" = 0
check "the fallback passes only the selected app ID to mas" has "$log" 'mas upgrade -- 12345'
mv "$tmp/fzf" "$bin/fzf"
ln -s "$tmp/fake" "$bin/fleet-apply"
for call in default nix system brew; do
  if [ "$call" = default ]; then zrun update; else zrun update -y "$call"; fi
  check "the server blocks $call before any tool runs" test ! -s "$log"
  check "the server redirects $call to deploy" has "$out" 'just deploy'
  check "the server returns failure for $call" test "$rc" = 1
done
zrun update --list brew
check "the fleet marker still permits read-only listing" test "$rc" = 0
check "listing on a server never installs" no_installs
rm "$bin/fleet-apply"
mv "$bin/nix" "$tmp/nix"
mv "$bin/darwin-rebuild" "$tmp/darwin-rebuild"
zrun update -y nix
check "an absent Nix installation is skipped cleanly" test "$rc" = 0
check "an absent Nix installation never queries the host" test ! -s "$log"
mv "$tmp/nix" "$bin/nix"
mv "$tmp/darwin-rebuild" "$bin/darwin-rebuild"
mv "$bin/brew" "$tmp/brew"
zrun outdated brew
check "outdated works without brew" test "$rc" = 0
check "outdated does not call absent brew" test ! -s "$log"
mv "$tmp/brew" "$bin/brew"

printf '\nNix transactions\n'
cp "$repo/update-rules.conf" "$rules"
LOCK_FAIL=1 zrun update -y nix
check "a failing input refresh propagates" test "$rc" = 1
check "refresh failure keeps the original lock" same_lock
check "refresh failure never builds or switches" lacks "$log" 'build --no-link'
BUILD_FAIL=1 zrun update -y nix
check "build failure propagates" test "$rc" = 1
check "build failure leaves flake.lock byte-identical" same_lock
check "build failure never reaches sudo" lacks "$log" 'sudo '
SWITCH_FAIL=1 zrun update -y nix
check "switch failure propagates" test "$rc" = 1
check "switch failure restores the original lock byte for byte" same_lock
check "the package diff was shown before the switch attempt" has "$out" 'kubectl: 1.36.0 -> 1.36.2'
tty_run 'Install 2 selected update(s)?=y' 'Switch testhost to the built Nix updates?=n' -- "$tmp/zrun" update nix
check "declining the switch leaves flake.lock byte-identical" same_lock
check "declining the switch reports both input rows skipped" has "$out" '2 skipped'
check "declining the switch never reaches sudo" lacks "$log" 'sudo '
for stage in build switch; do
  INTERRUPT="$stage" tty_run "Interrupt in $stage=^C" -- "$tmp/zrun" update -y nix
  check "Ctrl-C during $stage returns 130" test "$rc" = 130
  check "Ctrl-C during $stage keeps flake.lock byte-identical" same_lock
  check "Ctrl-C during $stage cleans up the temporary flake" clean_scratch
done
printf '%s\n' 'nix | kubectl | minimum | 1.37 | Wait for the cluster.' >>"$rules"
zrun update -y nix
check "a Nix package hold names its package and input" has "$out" 'Nix package holds affect nixpkgs.'
check "a Nix package hold explains the violated rule" has "$out" 'kubectl (1.36.2) is held by minimum 1.37'
check "the other input still switches" has "$out" 'updated input home-manager'
check "the nixpkgs revision remains held" has "$lock" '"rev": "pkgs-old"'
check "the selected home-manager revision is written" has "$lock" '"rev": "hm-new"'
cp "$tmp/original-lock" "$lock"
tty_run 'Install 2 selected update(s)?=y' 'Include these held Nix input updates this time?=yes' \
  'Switch testhost to the built Nix updates?=y' -- "$tmp/zrun" update nix
check "an explicit Nix package hold override can switch" test "$rc" = 0
check "the hold override writes the reviewed nixpkgs revision" has "$lock" '"rev": "pkgs-new"'
cp "$tmp/original-lock" "$lock"
printf '%s\n' 'input | home-manager | never | - | Wait for the migration.' >>"$rules"
zrun update --list nix
check "an input rule appears in the review" has "$out" 'never (Wait for the migration.)'
TOGGLE='input   nixpkgs,input   home-manager' tty_run 'Install 1 selected update(s)?=y' \
  'Switch testhost to the built Nix updates?=n' -- "$tmp/zrun" update nix
check "a held input can replace the default selection" test "$rc" = 0
check "the input rule leaves both inputs untouched" same_lock
check "successful and declined runs clean up their temporary flakes" clean_scratch

printf '\n%d passed, %d failed\n' "$passed" "$failed"
test "$failed" = 0
