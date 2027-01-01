"""Plan, build, and activate nix-darwin input updates."""

from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tempfile

from common import Candidate, INPUT_NAME, UpdateError, clean, holds, run


LOCK_FLAGS = ("--no-update-lock-file", "--no-write-lock-file")
CURRENT_SYSTEM = "/run/current-system"
IGNORE_FLAKE = shutil.ignore_patterns(".git", "result", "result-*")


def locked_inputs(contents):
    lock = json.loads(contents)
    nodes = lock["nodes"]
    inputs = nodes[lock["root"]].get("inputs", {})

    def signature(ref, parents=()):
        # A follows path stays a reference. Its target is another input the user
        # can select on its own.
        if isinstance(ref, list):
            return ref
        if ref in parents:
            raise UpdateError("The flake lock contains a cycle")
        node = nodes[ref]
        children = {key: signature(value, (*parents, ref)) for key, value in node.get("inputs", {}).items()}
        return node["locked"], children

    return {key: signature(value) for key, value in inputs.items()}


def revision(signature):
    locked = signature[0]
    value = locked.get("rev") or locked.get("narHash") or "unknown"
    if not isinstance(value, str) or clean(value) != value:
        raise UpdateError("The flake lock contains an invalid revision")
    return value


def flake_stamp(flake):
    stamps = {}
    for directory, subdirectories, files in os.walk(flake):
        ignored = IGNORE_FLAKE(directory, subdirectories + files)
        subdirectories[:] = [name for name in subdirectories if name not in ignored]
        for name in subdirectories + files:
            path = Path(directory) / name
            if name in ignored or path == flake / "flake.lock":
                continue
            info = path.lstat()
            if not stat.S_ISDIR(info.st_mode):
                stamps[path] = (info.st_ino, info.st_size, info.st_mtime_ns)
    return stamps


def store_package(path, store):
    prefix = f"{store}/"
    if not path.startswith(prefix):
        raise UpdateError(f"Nix returned a path outside the store: {path!r}")
    match = re.fullmatch(r"[a-z0-9]{32}-([A-Za-z0-9+._?=-]+)", path[len(prefix):])
    if not match:
        raise UpdateError(f"Nix returned an invalid store path: {path!r}")
    return match[1]


def closure_versions(output, store):
    packages = {}
    for path in output.splitlines():
        # Nix store names use the first hyphen followed by a digit to start a version.
        name = store_package(path, store)
        split_at = re.search(r"-(?=[0-9])", name)
        package = name[:split_at.start()] if split_at else name
        version = name[split_at.end():] if split_at else "unknown"
        version = re.sub(r"-(?:bin|dev|doc|info|lib|man)$", "", version)
        packages.setdefault(package, set()).add(version)
    return packages


def atomic_lock(path, contents, mode):
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".update-lock-", delete=False) as handle:
        temp = Path(handle.name)
        try:
            os.fchmod(handle.fileno(), mode)
            handle.write(contents)
            handle.flush()
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


class NixUpdate:
    def __init__(self, nix, rebuild, home):
        self.nix = nix
        self.rebuild = rebuild
        self.flake = home / ".dotfiles/nix"
        self.lock = self.flake / "flake.lock"
        self.state = home / ".local/state/stow-to-hm"
        xdg_state = Path(os.environ.get("XDG_STATE_HOME") or home / ".local/state")
        self.journal_dirs = {self.state, xdg_state / "stow-to-hm"}
        self.store = os.environ.get("NIX_STORE_DIR", "/nix/store")

    def cli(self, *args, **kwargs):
        return run(self.nix, "--extra-experimental-features", "nix-command flakes", *args, **kwargs)

    def check_journal(self):
        for state_dir in self.journal_dirs:
            journal = state_dir / f"{self.host}.journal"
            if journal.exists() or journal.is_symlink():
                raise UpdateError("A Stow to Home Manager handover is unfinished. "
                                  "Run just stow-to-hm or just hm-to-stow first.")

    def preview(self, stack):
        self.host = run("scutil", "--get", "LocalHostName", capture=True).strip()
        if not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", self.host):
            raise UpdateError(f"LocalHostName {self.host!r} is not a registry host name")
        self.check_journal()
        known = self.cli(
            "eval", "--raw", *LOCK_FLAGS, "--apply",
            f'c: if builtins.hasAttr "{self.host}" c then "yes" else "no"',
            "--", f"{self.flake}#darwinConfigurations", capture=True,
        ).strip()
        if known != "yes":
            raise UpdateError(f"{self.host} is no host of {self.flake}. See nix/hosts/hosts.toml.")
        if not stat.S_ISREG(self.lock.lstat().st_mode):
            raise UpdateError("nix/flake.lock must be a regular file")
        self.original = self.lock.read_bytes()
        self.source_stamp = flake_stamp(self.flake)
        self.original_inputs = locked_inputs(self.original)
        names = [name for name, value in self.original_inputs.items() if not isinstance(value, list)]
        if any(not INPUT_NAME.fullmatch(name) for name in names):
            raise UpdateError("The flake lock contains an invalid input name")
        if not names:
            return []
        temp = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="update-nix-"))) / "flake"
        shutil.copytree(self.flake, temp, symlinks=True, ignore=IGNORE_FLAKE)
        self.copy = temp
        self.copy_lock = temp / "flake.lock"
        self.offered = self.refresh(names)
        self.offered_inputs = locked_inputs(self.offered)
        if self.original_inputs.keys() != self.offered_inputs.keys():
            raise UpdateError("The flake input names changed. Bring nix/flake.lock in sync with flake.nix first.")
        rows = []
        for name in names:
            old = self.original_inputs[name]
            new = self.offered_inputs[name]
            if new != old:
                before, after = revision(old), revision(new)
                note = "Dependency locks changed" if before == after else ""
                rows.append(Candidate("input", name, name, before, after, note=note))
        self.rows = {row.key for row in rows}
        return rows

    def refresh(self, names):
        self.copy_lock.write_bytes(self.original)
        self.cli("flake", "update", "--flake", f"path:{self.copy}", "--", *names,
                 capture=True, stderr=subprocess.PIPE)
        return self.copy_lock.read_bytes()

    def prepare(self, names):
        if set(names) == self.rows:
            contents = self.offered
        else:
            contents = self.refresh(names)
        inputs = locked_inputs(contents)
        expected = {
            name: self.offered_inputs[name] if name in names else value
            for name, value in self.original_inputs.items()
        }
        if inputs != expected:
            raise UpdateError("The selected input locks differ from the preview. Run update again to review them.")
        self.copy_lock.write_bytes(contents)
        return contents

    def build(self):
        print(f"Building the selected Nix inputs for {self.host}…")
        # Use the same checkout reference as darwin-rebuild. This preserves Git
        # flake semantics while the alternative lock keeps the build read-only.
        output = self.cli(
            "build", "--no-link", "--print-out-paths", *LOCK_FLAGS, "--reference-lock-file",
            self.copy_lock, "--", f"{self.flake}#darwinConfigurations.{self.host}.system", capture=True,
        ).strip()
        store_package(output, self.store)
        return output

    def package_holds(self, output, rules):
        if not rules:
            return []
        old = closure_versions(self.cli("path-info", "--recursive", "--", CURRENT_SYSTEM, capture=True), self.store)
        new = closure_versions(self.cli("path-info", "--recursive", "--", output, capture=True), self.store)
        if not old or not new:
            raise UpdateError("Nix returned an empty system closure")
        blocked = []
        for package in sorted(old.keys() | new.keys()):
            old_versions = old.get(package, set())
            new_versions = new.get(package, set())
            if old_versions == new_versions:
                continue
            for version in sorted(new_versions - old_versions or new_versions or {"unknown"}):
                row = Candidate("nix", package, package, available=version)
                blocked.extend(f"{package} ({version}) is held by {reason}" for reason in holds(row, rules))
        return blocked

    @contextmanager
    def switch_lock(self):
        # Share the cutover lock so a link handover cannot start during the switch.
        self.state.mkdir(parents=True, exist_ok=True)
        if self.state.is_symlink():
            raise UpdateError(f"The cutover state directory is a symlink: {self.state}")
        descriptor = os.open(self.state / "run.lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            if not stat.S_ISREG(os.fstat(descriptor).st_mode):
                raise UpdateError("The cutover switch lock must be a regular file")
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise UpdateError("Another Nix switch or Stow to Home Manager handover is running.") from None
            yield
        finally:
            os.close(descriptor)

    def switch(self, contents):
        with self.switch_lock():
            self.check_journal()
            mode = self.lock.lstat().st_mode
            if not stat.S_ISREG(mode) or self.lock.read_bytes() != self.original:
                raise UpdateError("nix/flake.lock changed during the review. Run update again.")
            if flake_stamp(self.flake) != self.source_stamp:
                raise UpdateError("The Nix configuration changed during the review. Run update again.")
            switched = False
            try:
                atomic_lock(self.lock, contents, stat.S_IMODE(mode))
                run("sudo", "-H", self.rebuild, "switch", "--flake", f"{self.flake}#{self.host}", *LOCK_FLAGS)
                switched = True
            finally:
                if not switched:
                    current = self.lock.read_bytes()
                    if current == contents:
                        atomic_lock(self.lock, self.original, stat.S_IMODE(mode))
                        print("The original nix/flake.lock was restored.")
                    elif current != self.original:
                        raise UpdateError("nix/flake.lock was edited during the switch. Check the current lock.")
            print("Commit nix/flake.lock to share the selected input versions.")

    def apply(self, pending, rules, confirm, record):
        while pending:
            try:
                contents = self.prepare([row.key for row in pending])
                output = self.build()
                print("Nix package changes in the built system")
                self.cli("store", "diff-closures", "--", CURRENT_SYSTEM, output)
                blocked = self.package_holds(output, rules)
                if blocked:
                    held = [row for row in pending if row.key == "nixpkgs" or row.key.startswith("nixpkgs-")]
                    held = held or pending
                    inputs = ", ".join(row.key for row in held)
                    print(f"Nix package holds affect {inputs}. Packages move with their inputs.")
                    for reason in blocked:
                        print(f"  {reason}")
                    if not confirm("Include these held Nix input updates this time?", override=True):
                        for row in held:
                            record("held", row.label, ", ".join(blocked))
                        pending = [row for row in pending if row not in held]
                        continue
                if not confirm(f"Switch {self.host} to the built Nix updates?"):
                    for row in pending:
                        record("skipped", row.label, "Switch declined")
                    return
                self.switch(contents)
            except (UpdateError, OSError, ValueError, KeyError, TypeError) as error:
                for row in pending:
                    record("failed", row.label, str(error))
            else:
                for row in pending:
                    record("updated", row.label)
            return
