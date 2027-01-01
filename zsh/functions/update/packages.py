"""Discover and apply the package managers' per-item updates."""

import json
import os
from pathlib import Path
import re
import tempfile

from common import Candidate, CRATE_NAME, PACKAGE_NAME, UpdateError, clean, numeric_version, run


BREW_ENV = {
    key: value for key, value in os.environ.items() if key != "HOMEBREW_UPGRADE_GREEDY"
}
BREW_ENV.update(
    HOMEBREW_NO_AUTO_UPDATE="1",
    HOMEBREW_NO_INSTALL_CLEANUP="1",
    HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK="1",
)

# With HOMEBREW_NO_AUTO_UPDATE, brew never downloads its catalogue again once it has one. Discovery
# asks for a fresh copy; later steps keep the one the user has reviewed.
BREW_FRESH_ENV = {**BREW_ENV, "HOMEBREW_FORCE_API_AUTO_UPDATE": "1"}

BREW_OPTIONS = {"brew": ("--formula",), "cask": ("--cask", "--greedy-auto-updates")}


def refresh_brew():
    """Update Homebrew and its third-party taps, which the catalogue download does not cover."""
    run("brew", "update", env=BREW_ENV)


def cleanup_brew():
    run("brew", "cleanup", env=BREW_ENV)


def brew_declarations():
    store = os.environ.get("NIX_STORE_DIR", "/nix/store")
    activation = Path("/run/current-system/activate")
    candidates = []
    if activation.is_file():
        pattern = rf"{re.escape(store)}/[a-z0-9]+-Brewfile"
        candidates.extend(re.findall(pattern, activation.read_text(encoding="utf-8")))
    fallback = os.environ.get("HOMEBREW_BUNDLE_FILE", "")
    if fallback.startswith(f"{store}/") and fallback.endswith("-Brewfile"):
        candidates.append(fallback)
    for path in candidates:
        try:
            text = Path(path).read_text(encoding="utf-8")
        except OSError:
            continue
        return {
            "brew": re.findall(r'^\s*brew\s+"([^"]+)"', text, re.MULTILINE),
            "cask": re.findall(r'^\s*cask\s+"([^"]+)"', text, re.MULTILINE),
        }
    raise UpdateError("nix-darwin's Brewfile was not found. Switch first with update nix.")


def brew_outdated(source, name=None):
    collection = "formulae" if source == "brew" else "casks"
    options = BREW_OPTIONS[source]
    tail = ("--", name) if name is not None else ()
    output = run("brew", "outdated", *options, "--json=v2", *tail, capture=True,
                 env=BREW_FRESH_ENV if name is None else BREW_ENV)
    try:
        rows = []
        records = json.loads(output)[collection]
        if not isinstance(records, list):
            raise ValueError(f"{collection} should be an array")
        for record in records:
            key = record["name"]
            versions = record["installed_versions"]
            available = record["current_version"]
            if not PACKAGE_NAME.fullmatch(key) or not isinstance(versions, list) or not versions:
                raise ValueError("invalid package name or installed versions")
            version = clean(available).strip() or "unknown"
            installed = ", ".join(clean(value).strip() or "unknown" for value in versions)
            unavailable = "Pinned in Homebrew. Unpin it there to upgrade." if record.get("pinned") else ""
            rows.append(Candidate(source, key, key, installed, version, unavailable=unavailable))
        return rows
    except (ValueError, KeyError, TypeError) as error:
        raise UpdateError(f"brew outdated {options[0]} returned unreadable JSON ({error})") from None


def declared_brew(rows, entries):
    by_name = {row.key: row for row in rows}
    by_short_name = {row.key.rsplit("/", 1)[-1]: row for row in rows if "/" not in row.key}
    declared = []
    for key in entries:
        if not PACKAGE_NAME.fullmatch(key):
            raise UpdateError(f"Invalid Homebrew name in nix-darwin's Brewfile: {key!r}")
        row = by_name.get(key) or by_short_name.get(key.rsplit("/", 1)[-1])
        if row is not None:
            # Use the Brewfile spelling, including the tap when it provides one.
            declared.append(Candidate(row.source, key, key, row.installed, row.available,
                                      unavailable=row.unavailable))
    return declared


def casks_with_installers(rows):
    if not rows:
        return rows
    names = [row.key for row in rows]
    output = run("brew", "info", "--cask", "--json=v2", "--", *names, capture=True, env=BREW_ENV)
    try:
        casks = {record["token"]: record["artifacts"] for record in json.loads(output)["casks"]}
        for row in rows:
            artifacts = casks[row.key.rsplit("/", 1)[-1]]
            if any("manual" in installer for artifact in artifacts for installer in artifact.get("installer", [])):
                row.unavailable = "This cask has a manual installer."
        return rows
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        raise UpdateError(f"brew info --cask returned unreadable JSON ({error})") from None


def upgrade_brew(row, protected, formulae_known):
    options = BREW_OPTIONS[row.source]
    name = row.key.rsplit("/", 1)[-1]
    current = [item for item in brew_outdated(row.source, row.key) if item.key in (row.key, name)]
    if not current:
        # A previous selected upgrade can install this package as a dependency.
        versions = run("brew", "list", options[0], "--versions", "--", row.key, capture=True, env=BREW_ENV)
        if any(fields[0] in (row.key, name) and row.available in fields[1:]
               for line in versions.splitlines() if (fields := line.split())):
            return False
    if not any(item.available == row.available and not item.unavailable for item in current):
        raise UpdateError("Homebrew's offer changed. Run update again to review it.")
    if protected or (row.source == "cask" and not formulae_known):
        dependencies = run(
            "brew", "deps", options[0], "--full-name", "--include-build", "--include-implicit",
            "--include-optional", "--", row.key, capture=True, env=BREW_ENV,
        ).split()
        if any(not PACKAGE_NAME.fullmatch(name) for name in dependencies):
            raise UpdateError("brew deps returned an invalid package name")
        blocked = protected.intersection(name.rsplit("/", 1)[-1] for name in dependencies)
        if blocked:
            raise UpdateError(f"Homebrew may upgrade unselected dependencies ({', '.join(sorted(blocked))})")
        if dependencies and row.source == "cask" and not formulae_known:
            raise UpdateError("The formula list is unavailable. Homebrew may upgrade its dependencies.")
    run("brew", "upgrade", "--no-ask", *options, "--", row.key, env=BREW_ENV)
    return True


MAS_ROW = re.compile(r"\s*([0-9]+)\s+(.+?)\s+\(([^()]+?)\s*(?:->|→|<)\s*([^()]+?)\)\s*")


def mas_outdated():
    help_text = run("mas", "outdated", "--help", capture=True)
    options = ["--inaccurate"] if "--inaccurate" in help_text else []
    if "--json" in help_text:
        output = run("mas", "outdated", *options, "--json", capture=True)
        # 7.0 emits a stream of objects. Some Apple names contain raw control characters.
        decoder = json.JSONDecoder(strict=False)
        while output.strip():
            record, end = decoder.raw_decode(output.lstrip())
            output = output.lstrip()[end:]
            yield mas_row(str(record["adamID"]), record["name"], record["version"], record["newVersion"])
        return
    for line in run("mas", "outdated", *options, capture=True).splitlines():
        if not line.strip():
            continue
        match = MAS_ROW.fullmatch(line)
        if not match:
            raise UpdateError(f"Unrecognized mas outdated row {clean(line)!r}")
        yield mas_row(*match.groups())


def mas_row(app_id, name, installed, version):
    if not re.fullmatch(r"[0-9]+", app_id):
        raise UpdateError(f"Invalid Mac App Store ID {app_id!r}")
    return Candidate("mas", app_id, clean(name).strip() or app_id, clean(installed).strip() or "unknown",
                     clean(version).strip() or "unknown", note=f"App Store ID {app_id}")


def upgrade_mas(row):
    if not any(item.key == row.key and item.available == row.available for item in mas_outdated()):
        raise UpdateError("The App Store offer changed. Run update again to review it.")
    run("mas", "upgrade", "--", row.key)


CARGO_INSTALLED = re.compile(r"([A-Za-z0-9][A-Za-z0-9_-]*) v([^\s:]+)(?: \((.+)\))?:")
CRATE_VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?(?:\+[A-Za-z0-9.-]+)?")


def crate_version(name):
    key = name.lower()
    if len(key) <= 2:
        index = str(len(key))
    elif len(key) == 3:
        index = f"3/{key[0]}"
    else:
        index = f"{key[:2]}/{key[2:4]}"
    output = run(
        "curl", "--disable", "--fail", "--silent", "--show-error", "--max-time", "20",
        "--", f"https://index.crates.io/{index}/{key}", capture=True,
    )
    versions = []
    for line in output.splitlines():
        data = json.loads(line)
        version = data["vers"]
        if not CRATE_VERSION.fullmatch(version) or not isinstance(data["yanked"], bool):
            raise UpdateError("Invalid crates.io index entry")
        if not data["yanked"] and "-" not in version.split("+", 1)[0]:
            versions.append(version)
    if not versions:
        raise UpdateError("The crates.io index has no unyanked stable release")
    return max(versions, key=numeric_version)


def cargo_outdated(repo, fail):
    installed = {}
    manifest = Path(os.environ.get("CARGO_TOOLS_LIST") or repo / "_install/cargo-tools.list")
    entries = manifest.read_text(encoding="utf-8").splitlines()
    for line in run("cargo", "install", "--list", capture=True).splitlines():
        if not line or line[0].isspace():
            continue
        record = CARGO_INSTALLED.fullmatch(line)
        if not record:
            raise UpdateError("Unrecognized cargo install --list output")
        name, version, source = record.groups()
        installed[name] = (version, source or "")

    seen = set()
    for line in entries:
        entry = line.split("#", 1)[0].strip()
        if not entry:
            continue
        name, _, pin = entry.split()[0].partition("@")
        try:
            if not CRATE_NAME.fullmatch(name) or name in seen:
                raise UpdateError(f"Invalid or duplicate crate name {name!r} in {manifest}")
            seen.add(name)
            current, source = installed.get(name, ("", ""))
            fields = entry.split()[1:]
            if fields:
                git = re.fullmatch(r"git=https://[^\s]+", fields[0])
                rev = re.fullmatch(r"rev=([0-9a-f]{7,40})", fields[1]) if len(fields) == 2 else None
                if pin or not git or not rev:
                    raise UpdateError(f"Invalid Git pin in {manifest}")
                available = rev[1]
                if "#" in source:
                    current = source.rsplit("#", 1)[-1]
                    if current and (available.startswith(current) or current.startswith(available)):
                        continue
                spec = entry
            elif pin:
                if not CRATE_VERSION.fullmatch(pin):
                    raise UpdateError(f"Invalid version pin in {manifest}")
                if pin == current:
                    continue
                available, spec = pin, entry
            else:
                available = crate_version(name)
                if current and numeric_version(current) >= numeric_version(available):
                    continue
                spec = f"{name}@{available}"
            yield Candidate("cargo", name, name, current or "not installed", available, spec=spec)
        except (UpdateError, OSError, ValueError, KeyError, TypeError) as error:
            fail(f"cargo {clean(name)}", error)


def upgrade_cargo(row, repo):
    # Reuse the manifest installer with one selected crate and its reviewed version.
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as manifest:
        manifest.write(f"{row.spec}\n")
        manifest.flush()
        run("bash", repo / "_install/cargo-tools.sh", "--update",
            env={**os.environ, "CARGO_TOOLS_LIST": manifest.name})
