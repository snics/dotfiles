"""Shared update rows, command execution, and rules."""

from dataclasses import dataclass
import re
import subprocess
import unicodedata


class UpdateError(Exception):
    pass


def run(*args, capture=False, **kwargs):
    try:
        process = subprocess.run(
            args, check=True, text=True, encoding="utf-8", errors="replace",
            stdout=subprocess.PIPE if capture else None, **kwargs,
        )
    except subprocess.CalledProcessError as error:
        if error.returncode in (-2, 130):
            raise KeyboardInterrupt from None
        command = " ".join(str(arg) for arg in args[:3] if arg != "--")
        details = (error.stderr or "").strip().splitlines()
        hint = f" ({clean(details[-1])})" if details else ""
        raise UpdateError(f"{command} exited {error.returncode}{hint}") from None
    return process.stdout if capture else None


def clean(text):
    """Keep control characters and terminal escapes out of candidate rows."""
    return "".join(char for char in text if unicodedata.category(char)[0] != "C")


PACKAGE_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.+@-]*(?:/[A-Za-z0-9][A-Za-z0-9_.+@-]*){0,2}")
CRATE_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]*")
INPUT_NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_-]*")
VERSION = re.compile(
    r"v?([0-9]+(?:\.[0-9]+)*)(?:(?:-|(?=[A-Za-z]))([A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*))?"
    r"(?:_([0-9]+))?((?:,[0-9]+)*)(?:\+[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*)?"
)


def numeric_version(version):
    """Compare release components, prereleases, Brew revisions and cask builds."""
    match = VERSION.fullmatch(version) if len(version) <= 128 else None
    if not match:
        raise ValueError(f"unrecognized numeric version {version!r}")
    core, prerelease, revision, builds = match.groups()
    parts = tuple(map(int, core.split(".")))
    while len(parts) > 1 and parts[-1] == 0:
        parts = parts[:-1]
    prerelease_parts = tuple(
        (0, int(token)) if token.isdigit() else (1, token.lower())
        for token in re.findall(r"[0-9]+|[A-Za-z]+", prerelease or "")
    )
    build_numbers = tuple(map(int, builds[1:].split(","))) if builds else ()
    return parts, prerelease is None, prerelease_parts, int(revision or 0), build_numbers


@dataclass
class Candidate:
    source: str
    key: str
    name: str
    installed: str = "unknown"
    available: str = "unknown"
    note: str = ""
    unavailable: str = ""
    spec: str = ""

    @property
    def label(self):
        return f"{self.source} {self.name}"


@dataclass
class Rule:
    source: str
    name: str
    action: str
    version: str
    reason: str

    def hold(self, row):
        names = {row.name, row.key}
        if row.source in ("brew", "cask"):
            names.add(row.key.rsplit("/", 1)[-1])
        if self.source not in ("any", row.source) or self.name not in names:
            return ""
        if self.action == "never":
            return f"never ({self.reason})"
        if row.available == "unknown":
            return f"{self.action} {self.version} ({self.reason}). The new version is unknown."
        if self.action == "minimum":
            try:
                if row.source == "input" and re.fullmatch(r"[a-fA-F0-9]{7,64}", row.available):
                    raise ValueError("Git revision")
                allowed = numeric_version(row.available) >= numeric_version(self.version)
            except ValueError:
                return f"minimum {self.version} ({self.reason}). Cannot compare {row.available}."
        elif self.action == "only":
            allowed = row.available.startswith(self.version[:-1])
        else:
            allowed = self.version != row.available
        return "" if allowed else f"{self.action} {self.version} ({self.reason})"


def holds(row, rules):
    return [reason for rule in rules if (reason := rule.hold(row))]


def read_rules(path):
    rules = []
    header = False
    for number, line in enumerate(path.read_text(encoding="utf-8").split("\n"), 1):
        try:
            if clean(line.replace("\t", "")) != line.replace("\t", ""):
                raise ValueError("rule contains a control character")
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if not header:
                if line != "version 1":
                    raise ValueError("expected 'version 1'")
                header = True
                continue
            fields = [field.strip() for field in line.split("|")]
            if len(fields) != 5 or not all(fields):
                raise ValueError("expected source | name | action | version | reason")
            source, name, action, version, reason = fields
            if source not in ("brew", "cask", "mas", "cargo", "nix", "input", "any"):
                raise ValueError(f"unknown source {source!r}")
            if source in ("brew", "cask", "nix") and not PACKAGE_NAME.fullmatch(name):
                raise ValueError(f"invalid package name {name!r}")
            if source == "input" and not INPUT_NAME.fullmatch(name):
                raise ValueError(f"invalid input name {name!r}")
            if source == "cargo" and not CRATE_NAME.fullmatch(name):
                raise ValueError(f"invalid crate name {name!r}")
            if action == "minimum":
                numeric_version(version)
            elif action == "only":
                if not re.fullmatch(r"v?[0-9]+(?:\.[0-9]+)*\.\*", version):
                    raise ValueError("only requires a prefix such as 0.11.*")
            elif action == "skip":
                if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.,+:/=~-]*", version):
                    raise ValueError("skip requires one literal version")
            elif action != "never" or version != "-":
                raise ValueError("expected never with '-', only, minimum, or skip")
            rules.append(Rule(source, name, action, version, reason.replace("\t", " ")))
        except ValueError as error:
            raise UpdateError(f"{path}:{number} {error}") from None
    if not header:
        raise UpdateError(f"{path} is missing the 'version 1' header")
    return rules
