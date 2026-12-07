#!/usr/bin/env python3
"""fleet_registry — the data side of _install/fleet.sh.

Host registry edits (nix/hosts/hosts.toml), .sops.yaml rendering, SSH → age key
conversion and secret payloads. Standard library only.

Registry commands need Python >= 3.11 (tomllib). `age-from-ssh` and `exists` also
run on the Command Line Tools' Python 3.9, which bootstrap.sh and bootstrap-nix.sh
meet on a fresh Mac — so keep this file free of newer syntax and import tomllib
lazily. Without tomllib, `exists` reads the registry with a strict subset reader
that refuses (exit 3, "cannot tell") rather than guess; Nix's own evaluation of the
registry decides once Nix is installed. `exists` exits 1 ("absent") only after it
read the whole registry: invalid TOML or UTF-8 and parser limits (nesting depth,
integer size) are 3 as well.

Registry edits are textual (comments and layout survive) and are verified by
re-parsing: an edit that would change anything but the intended keys is refused
and the file is left as it was.
"""

from __future__ import annotations

import argparse
import base64
import copy
import json
import os
import re
import secrets
import sys
import tempfile
from pathlib import Path

REGISTRY = Path("nix/hosts/hosts.toml")
ADMINS = Path("nix/keys/admins.age")
SOPS_CONFIG = Path(".sops.yaml")
FEATURES_DIR = Path("nix/features")
SSH_KEYS_DIR = Path("nix/keys/ssh")

# Same rule as nix/lib/default.nix: valid HostName, LocalHostName, flake attr, Tailscale name.
NAME_RE = re.compile(r"[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
# Feature files and secret groups: plain lowercase names, never paths.
SLUG_RE = re.compile(r"[a-z0-9]([a-z0-9-]*[a-z0-9])?")
# macOS short account names.
USER_RE = re.compile(r"[a-z_][a-z0-9_.-]{0,31}")
# Whatever `ssh` accepts as a destination, minus anything that could be read as an option.
SSH_HOST_RE = re.compile(r"[A-Za-z0-9_.@:%\[\]][A-Za-z0-9_.@:%\[\]-]*")
ROLES = ("server", "workstation")

# Nod self-host stack whose deployment/self-host/{.env.example,setup.sh} nod-env mirrors.
NOD_TAG = "nod-v0.10.1"


class FleetError(Exception):
    """A user-facing error: printed without a traceback, exit status 1."""


def matches(regex: re.Pattern, value: str) -> bool:
    return regex.fullmatch(value) is not None


# ── TOML registry ─────────────────────────────────────────────────────────


def parse_toml(text: str, origin: str) -> dict:
    try:
        import tomllib
    except ImportError:
        raise FleetError(
            "this command needs Python >= 3.11 (tomllib); this is " + sys.version.split()[0]
        ) from None
    try:
        return tomllib.loads(text)
    except tomllib.TOMLDecodeError as e:
        raise FleetError(f"{origin}: {e}") from None
    except (RecursionError, MemoryError, ValueError) as e:  # parser limits: nesting depth, integer digits
        raise FleetError(f"{origin}: beyond what the TOML parser reads ({type(e).__name__}: {e})") from None


def read_registry_text(root: Path) -> str:
    """The registry as written: UTF-8, its line ends untouched. Text mode would turn a lone CR
    into a newline (universal newlines) — one TOML refuses, and that could reveal a [header]."""
    path = root / REGISTRY
    try:
        raw = path.read_bytes()
    except FileNotFoundError:
        raise FleetError(f"{REGISTRY} not found in {root}") from None
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError as e:
        raise FleetError(f"{REGISTRY} is not UTF-8 ({e})") from None


def read_registry(root: Path) -> tuple[str, dict]:
    text = read_registry_text(root)
    return text, parse_toml(text, str(REGISTRY))


class RegistryUnreadable(FleetError):
    """Without tomllib, the registry holds TOML the subset reader does not read: the answer is
    unknown (exit status 3), never a guess."""


_BARE_KEY_RE = re.compile(r"[A-Za-z0-9_-]+")
_INTEGER_RE = re.compile(r"[+-]?(?:0|[1-9](?:_?[0-9])*)")
# TOML's integer range (Nix refuses more; tomllib reads up to its 4300-digit limit, then fails).
_INT_MIN, _INT_MAX = -(2**63), 2**63 - 1
# Arrays the subset reads nested; deeper ones are refused before Python's recursion limit.
_MAX_DEPTH = 32
_ESCAPES = {"b": "\b", "t": "\t", "n": "\n", "f": "\f", "r": "\r", '"': '"', "\\": "\\"}
_HEX = "0123456789abcdefABCDEF"


class _SubsetReader:
    """The table names of a TOML document, for Pythons without tomllib (the Command Line Tools'
    3.9 on a fresh Mac). It reads the subset the registry is written in — comments, [table]
    headers whose name is a bare key, a "basic" string (TOML's escapes decoded) or a 'literal'
    one, and key = value lines with basic or literal strings, booleans, decimal 64-bit integers or
    arrays of them (across lines, with comments and a trailing comma; nested at most _MAX_DEPTH
    deep), lines ending in LF or CRLF. Anything else — multi-line strings, inline tables, dotted
    keys or headers, [[arrays of tables]], floats, dates, other escapes, a key or table twice, a
    lone CR, larger integers — raises RegistryUnreadable instead of being guessed at."""

    def __init__(self, text: str, origin: str) -> None:
        self.s, self.i, self.line, self.origin = text, 0, 1, origin

    def refuse(self, what: str) -> None:
        raise RegistryUnreadable(
            f"{self.origin}:{self.line}: {what} — needs a TOML parser (Python >= 3.11, or Nix once installed)"
        )

    def peek(self, n: int = 1) -> str:
        return self.s[self.i : self.i + n]

    def check_char(self, ch: str, where: str) -> None:
        if ch != "\t" and (ord(ch) < 0x20 or ch == "\x7f"):
            self.refuse(f"a control character in {where}")

    def newline(self) -> bool:
        """Consumes one LF or CRLF."""
        if self.peek() == "\n":
            self.i += 1
        elif self.peek(2) == "\r\n":
            self.i += 2
        else:
            return False
        self.line += 1
        return True

    def skip_blank(self) -> None:
        while self.peek() in (" ", "\t"):
            self.i += 1

    def skip_comment(self) -> None:
        if self.peek() == "#":
            self.i += 1
            while self.peek() not in ("", "\n") and self.peek(2) != "\r\n":
                self.check_char(self.peek(), "a comment")
                self.i += 1

    def end_of_line(self) -> None:
        self.skip_blank()
        self.skip_comment()
        if not self.newline() and self.peek() != "":
            self.refuse("text after a value or header")

    def basic_string(self) -> str:
        if self.peek(3) == '"""':
            self.refuse("a multi-line string")
        self.i += 1
        out = []
        while True:
            ch = self.peek()
            if ch in ("", "\n", "\r"):
                self.refuse("an unterminated string")
            self.i += 1
            if ch == '"':
                return "".join(out)
            if ch != "\\":
                self.check_char(ch, "a string")
                out.append(ch)
                continue
            esc = self.peek()
            self.i += 1
            if esc in _ESCAPES:
                out.append(_ESCAPES[esc])
            elif esc in ("u", "U"):
                digits = self.peek(4 if esc == "u" else 8)
                if len(digits) != (4 if esc == "u" else 8) or any(c not in _HEX for c in digits):
                    self.refuse("a broken \\u escape")
                code = int(digits, 16)
                if 0xD800 <= code <= 0xDFFF or code > 0x10FFFF:
                    self.refuse("a \\u escape that is no Unicode scalar value")
                out.append(chr(code))
                self.i += len(digits)
            else:
                self.refuse("an escape the subset does not read")

    def literal_string(self) -> str:
        if self.peek(3) == "'''":
            self.refuse("a multi-line string")
        self.i += 1
        start = self.i
        while self.peek() != "'":
            if self.peek() in ("", "\n", "\r"):
                self.refuse("an unterminated string")
            self.check_char(self.peek(), "a string")
            self.i += 1
        self.i += 1
        return self.s[start : self.i - 1]

    def key(self) -> str:
        if self.peek() == '"':
            return self.basic_string()
        if self.peek() == "'":
            return self.literal_string()
        m = _BARE_KEY_RE.match(self.s, self.i)
        if not m:
            self.refuse("a line the subset does not read")
        self.i = m.end()
        return m.group(0)

    def delimited(self, j: int) -> bool:
        """Whether the token ending before s[j] ends there (not a float, date, 0x…)."""
        return self.s[j : j + 1] in ("", " ", "\t", "\n", "\r", ",", "]", "#")

    def skip_array_space(self) -> None:
        while True:
            self.skip_blank()
            self.skip_comment()
            if not self.newline():
                return

    def value(self, depth: int = 0) -> None:
        ch = self.peek()
        if ch == '"':
            self.basic_string()
        elif ch == "'":
            self.literal_string()
        elif ch == "[":
            if depth >= _MAX_DEPTH:
                self.refuse(f"arrays nested deeper than {_MAX_DEPTH}")
            self.i += 1
            while True:
                self.skip_array_space()
                if self.peek() == "]":
                    break
                self.value(depth + 1)
                self.skip_array_space()
                if self.peek() == ",":
                    self.i += 1
                elif self.peek() != "]":
                    self.refuse("an array the subset does not read")
            self.i += 1
        elif ch == "{":
            self.refuse("an inline table")
        else:
            for word in ("true", "false"):
                if self.s.startswith(word, self.i) and self.delimited(self.i + len(word)):
                    self.i += len(word)
                    return
            m = _INTEGER_RE.match(self.s, self.i)
            if not m or not self.delimited(m.end()):
                self.refuse("a value the subset does not read (strings, booleans, integers, arrays)")
            digits = m.group(0).replace("_", "")
            if len(digits.lstrip("+-")) > 19 or not _INT_MIN <= int(digits) <= _INT_MAX:
                self.refuse("an integer beyond 64 bits")
            self.i = m.end()

    def tables(self) -> list:
        names, keys = [], {None: set()}
        current = None
        while True:
            self.skip_blank()
            if self.peek() == "":
                return names
            if self.peek() == "#" or self.peek() in ("\n", "\r"):
                self.end_of_line()
                continue
            if self.peek() == "[":
                if self.peek(2) == "[[":
                    self.refuse("an array of tables ([[…]])")
                self.i += 1
                self.skip_blank()
                name = self.key()
                self.skip_blank()
                if self.peek() != "]":
                    self.refuse("a dotted or broken table header")
                self.i += 1
                if name in keys or name in keys[None]:
                    self.refuse(f"[{name}] defined twice")
                keys[name] = set()
                names.append(name)
                current = name
                self.end_of_line()
                continue
            key = self.key()
            self.skip_blank()
            if self.peek() != "=":
                self.refuse("a dotted key, or a line that is neither key = value nor a [table]")
            self.i += 1
            self.skip_blank()
            if key in keys[current]:
                self.refuse(f"the key {key} twice")
            keys[current].add(key)
            self.value()
            self.end_of_line()


def host_names(text: str, origin: str) -> list:
    """Names of the host tables: parsed with tomllib, or without it by the subset reader."""
    try:
        import tomllib  # noqa: F401
    except ImportError:
        return _SubsetReader(text, origin).tables()
    return [name for name, table in parse_toml(text, origin).items() if isinstance(table, dict)]


def registry_has(root: Path, name: str) -> bool:
    """`exists`: whether the registry has the host table `name` — True or False only once the whole
    registry was read. Whatever stops that (TOML beyond the subset without tomllib, invalid TOML or
    UTF-8, a parser limit: nesting depth, integer size, memory) raises RegistryUnreadable: exit 3,
    "cannot tell", never a false 1. A registry that is not there has no hosts (1)."""
    if not (root / REGISTRY).exists():
        raise FleetError(f"{REGISTRY} not found in {root}")
    try:
        return name in host_names(read_registry_text(root), str(REGISTRY))
    except RegistryUnreadable:
        raise
    except Exception as e:  # FleetError (not UTF-8, invalid TOML, a limit), RecursionError, MemoryError, …
        raise RegistryUnreadable(f"{REGISTRY}: cannot read it ({type(e).__name__}: {e})") from None


def host_table(data: dict, name: str) -> dict:
    table = data.get(name)
    if not isinstance(table, dict):
        raise FleetError(f"unknown host '{name}' — not in {REGISTRY} (add it with `just host-add`)")
    return table


def normalized(name: str, table: dict) -> dict:
    """Registry entry with the defaults of nix/lib/default.nix applied."""
    role = table.get("role")
    user = table.get("user")
    return {
        "name": name,
        "role": role,
        "user": user,
        "computerName": table.get("computerName", name),
        "features": list(table.get("features", [])),
        "sshHost": table.get("sshHost", name),
        "channel": table.get("channel", "stable" if role == "server" else "unstable"),
        "vm": bool(table.get("vm", False)),
        "age": table.get("age"),
        "tailscaleRoutes": list(table.get("tailscaleRoutes", [])),
        "loginwindowText": table.get("loginwindowText"),
        "dotfilesPath": table.get("dotfilesPath", f"/Users/{user}/.dotfiles"),
        "system": table.get("system", "aarch64-darwin"),
    }


def toml_string(value: str) -> str:
    """A TOML basic string."""
    out = []
    for ch in value:
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif ord(ch) < 0x20 or ord(ch) == 0x7F:
            out.append("\\u%04x" % ord(ch))
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


ANY_HEADER_RE = re.compile(r"^[ \t]*\[")
AGE_KEY_RE = re.compile(r"^[ \t]*age[ \t]*=")
AGE_LINE_RE = re.compile(
    r"^(?P<indent>[ \t]*)age[ \t]*=[ \t]*"
    r"(?P<value>\"(?:[^\"\\\r\n]|\\.)*\"|'[^'\r\n]*')"
    r"(?P<rest>[^\r\n]*)(?P<nl>\r?\n)?$"
)


def table_span(lines: list[str], name: str) -> tuple[int, int]:
    """(header line, end) of `[name]`; end is the next table header or EOF."""
    header = re.compile(
        r"^[ \t]*\[[ \t]*(?:" + re.escape(name) + r'|"' + re.escape(name) + r'")[ \t]*\][ \t]*(?:#.*)?$'
    )
    start = next((i for i, line in enumerate(lines) if header.match(line.rstrip("\r\n"))), None)
    if start is None:
        raise FleetError(f"cannot find the [{name}] header in {REGISTRY} (inline or dotted tables are not edited)")
    end = next((i for i in range(start + 1, len(lines)) if ANY_HEADER_RE.match(lines[i])), len(lines))
    return start, end


def write_atomic(path: Path, text: str) -> None:
    mode = path.stat().st_mode & 0o777 if path.exists() else 0o644
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.tmp.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            f.write(text)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except FileNotFoundError:
            pass
        raise


def commit_registry(root: Path, new_text: str, expected: dict) -> None:
    """Write `new_text` only if it parses to exactly `expected`."""
    if parse_toml(new_text, str(REGISTRY)) != expected:
        raise FleetError(f"refusing the edit: it would change more than intended — {REGISTRY} left unchanged")
    write_atomic(root / REGISTRY, new_text)


def split_features(spec: str) -> list[str]:
    features: list[str] = []
    for f in re.split(r"[\s,]+", spec.strip()):
        if f and f not in features:
            features.append(f)
    return features


def add_host(
    root: Path, name: str, role: str, user: str, features: list[str], computer_name: str, ssh_host: str
) -> list[str]:
    """Append a host table; returns warnings."""
    text, data = read_registry(root)
    if not matches(NAME_RE, name):
        raise FleetError(
            f"invalid host name '{name}': use 1–63 lowercase letters, digits and inner hyphens "
            "(^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$)"
        )
    if name in data:
        raise FleetError(f"'{name}' is already in {REGISTRY}")
    if role not in ROLES:
        raise FleetError(f"invalid role '{role}': must be one of {', '.join(ROLES)}")
    if not matches(USER_RE, user):
        raise FleetError(f"invalid user '{user}': expected the macOS short name of the admin account")
    available = sorted(p.stem for p in (root / FEATURES_DIR).glob("*.nix"))
    for f in features:
        if not matches(SLUG_RE, f) or not (root / FEATURES_DIR / f"{f}.nix").is_file():
            raise FleetError(
                f"unknown feature '{f}' (no {FEATURES_DIR}/{f}.nix); available: {' '.join(available) or 'none'}"
            )
    if computer_name and (len(computer_name) > 255 or any(ord(c) < 0x20 or ord(c) == 0x7F for c in computer_name)):
        raise FleetError("invalid computer name: at most 255 characters, no control characters")
    if ssh_host and not matches(SSH_HOST_RE, ssh_host):
        raise FleetError(f"invalid sshHost '{ssh_host}': expected a host name, IP address or ssh alias")

    table: dict = {"role": role, "user": user}
    block = [f"[{name}]", f"role = {toml_string(role)}", f"user = {toml_string(user)}"]
    if computer_name:
        table["computerName"] = computer_name
        block.append(f"computerName = {toml_string(computer_name)}")
    if features:
        table["features"] = features
        block.append("features = [" + ", ".join(toml_string(f) for f in features) + "]")
    if ssh_host:
        table["sshHost"] = ssh_host
        block.append(f"sshHost = {toml_string(ssh_host)}")

    new_text = text
    if new_text and not new_text.endswith("\n"):
        new_text += "\n"
    if new_text and not new_text.endswith("\n\n"):
        new_text += "\n"
    new_text += "\n".join(block) + "\n"

    expected = copy.deepcopy(data)
    expected[name] = table
    commit_registry(root, new_text, expected)

    warnings = []
    if role == "server" and not sorted((root / SSH_KEYS_DIR / user).glob("*.pub")):
        warnings.append(
            f"no SSH key in {SSH_KEYS_DIR}/{user}/*.pub — {name} keeps password SSH logins "
            "until one exists. Create and publish one with `just fleet-key`."
        )
    return warnings


def set_age(root: Path, name: str, key: str) -> None:
    """Write or replace `age = "…"` in the host's table (other lines untouched)."""
    check_age_recipient(key)
    text, data = read_registry(root)
    host_table(data, name)
    lines = text.splitlines(keepends=True)
    start, end = table_span(lines, name)
    found = [i for i in range(start + 1, end) if AGE_KEY_RE.match(lines[i])]
    if len(found) > 1:
        raise FleetError(f"[{name}] has several `age` lines in {REGISTRY}")
    if found:
        i = found[0]
        m = AGE_LINE_RE.match(lines[i])
        if m:
            lines[i] = m.group("indent") + "age = " + toml_string(key) + m.group("rest") + (m.group("nl") or "\n")
        else:
            lines[i] = "age = " + toml_string(key) + "\n"
    else:
        content = [i for i in range(start + 1, end) if lines[i].strip() and not lines[i].lstrip().startswith("#")]
        at = content[-1] + 1 if content else start + 1
        if not lines[at - 1].endswith("\n"):
            lines[at - 1] += "\n"
        lines.insert(at, "age = " + toml_string(key) + "\n")
    expected = copy.deepcopy(data)
    expected[name]["age"] = key
    commit_registry(root, "".join(lines), expected)


# ── age recipients and SSH keys ───────────────────────────────────────────

BECH32_CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"
BECH32_CONST = 1
BECH32M_CONST = 0x2BC830A3


def _polymod(values: list[int]) -> int:
    generator = (0x3B6A57B2, 0x26508E6D, 0x1EA119FA, 0x3D4233DD, 0x2A1462B3)
    chk = 1
    for v in values:
        top = chk >> 25
        chk = (chk & 0x1FFFFFF) << 5 ^ v
        for i in range(5):
            if (top >> i) & 1:
                chk ^= generator[i]
    return chk


def _hrp_expand(hrp: str) -> list[int]:
    return [ord(c) >> 5 for c in hrp] + [0] + [ord(c) & 31 for c in hrp]


def _convert_bits(data, frombits: int, tobits: int, pad: bool) -> list[int]:
    acc = bits = 0
    out = []
    maxv = (1 << tobits) - 1
    for value in data:
        acc = (acc << frombits) | value
        bits += frombits
        while bits >= tobits:
            bits -= tobits
            out.append((acc >> bits) & maxv)
    if pad:
        if bits:
            out.append((acc << (tobits - bits)) & maxv)
    elif bits >= frombits or (acc << (tobits - bits)) & maxv:
        raise FleetError("invalid bech32 padding")
    return out


def bech32_encode(hrp: str, data: bytes) -> str:
    """Bech32 (BIP 173 checksum, no length limit) the way age encodes recipients."""
    values = _convert_bits(data, 8, 5, True)
    polymod = _polymod(_hrp_expand(hrp) + values + [0] * 6) ^ BECH32_CONST
    checksum = [(polymod >> 5 * (5 - i)) & 31 for i in range(6)]
    return hrp + "1" + "".join(BECH32_CHARSET[v] for v in values + checksum)


def bech32_decode(text: str) -> tuple[str, list[int], int]:
    """(hrp, 5-bit data without checksum, checksum constant)."""
    if text != text.lower():
        raise FleetError("age recipients are lowercase")
    pos = text.rfind("1")
    if pos < 1 or pos + 7 > len(text):
        raise FleetError("not a bech32 string")
    hrp, payload = text[:pos], text[pos + 1 :]
    values = [BECH32_CHARSET.find(c) for c in payload]
    if -1 in values or any(not 33 <= ord(c) <= 126 for c in hrp):
        raise FleetError("not a bech32 string")
    return hrp, values[:-6], _polymod(_hrp_expand(hrp) + values)


def check_age_recipient(text: str) -> None:
    """Accept X25519 recipients (age1…) and plugin/post-quantum ones (age1<name>1…)."""
    try:
        hrp, values, const = bech32_decode(text)
        if hrp == "age":
            if const != BECH32_CONST or len(_convert_bits(values, 5, 8, False)) != 32:
                raise FleetError("bad checksum or length")
        elif re.fullmatch(r"age1[a-z0-9]+", hrp):
            if const not in (BECH32_CONST, BECH32M_CONST):
                raise FleetError("bad checksum")
        else:
            raise FleetError("not an age recipient")
    except FleetError as e:
        raise FleetError(f"invalid age recipient '{text}' ({e})") from None


# Curve25519: field prime and the Edwards constant d = -121665/121666.
P = 2**255 - 19
D = (-121665 * pow(121666, P - 2, P)) % P


def ed25519_to_x25519(public: bytes) -> bytes:
    """Montgomery u = (1 + y) / (1 - y) of an Edwards point (RFC 7748 §4.1).

    Same result as filippo.io/edwards25519 Point.BytesMontgomery, which ssh-to-age and
    sops-nix use: non-canonical y is reduced, points off the curve are rejected.
    """
    if len(public) != 32:
        raise FleetError("an ed25519 public key has 32 bytes")
    y = (int.from_bytes(public, "little") & ((1 << 255) - 1)) % P
    y2 = y * y % P
    x2 = (y2 - 1) * pow(D * y2 + 1, P - 2, P) % P
    if x2 and pow(x2, (P - 1) // 2, P) != 1:
        raise FleetError("not a point on the ed25519 curve")
    if y == 1:
        raise FleetError("the ed25519 identity point is not a usable key")
    u = (1 + y) * pow((1 - y) % P, P - 2, P) % P
    return u.to_bytes(32, "little")


def ssh_ed25519_public(blob_b64: str) -> bytes:
    """The 32-byte key inside an `ssh-ed25519 AAAA…` blob (RFC 4253 string encoding)."""
    try:
        raw = base64.b64decode(blob_b64, validate=True)
    except ValueError:
        raise FleetError("invalid base64 in an ssh-ed25519 key") from None

    def string(off: int) -> tuple[bytes, int]:
        if off + 4 > len(raw):
            raise FleetError("truncated ssh-ed25519 key")
        n = int.from_bytes(raw[off : off + 4], "big")
        if off + 4 + n > len(raw):
            raise FleetError("truncated ssh-ed25519 key")
        return raw[off + 4 : off + 4 + n], off + 4 + n

    kind, off = string(0)
    if kind != b"ssh-ed25519":
        raise FleetError("the key blob is not ssh-ed25519")
    public, off = string(off)
    if len(public) != 32 or off != len(raw):
        raise FleetError("malformed ssh-ed25519 key")
    return public


def ssh_ed25519_keys(text: str) -> list[bytes]:
    """Distinct ed25519 keys in .pub, authorized_keys or ssh-keyscan lines."""
    keys: list[bytes] = []
    for line in text.splitlines():
        tokens = line.split()
        if not tokens or tokens[0].startswith("#"):
            continue
        for i, token in enumerate(tokens[:-1]):
            if token == "ssh-ed25519":
                key = ssh_ed25519_public(tokens[i + 1])
                if key not in keys:
                    keys.append(key)
                break
    return keys


def age_from_ssh(text: str, one: bool) -> list[str]:
    keys = ssh_ed25519_keys(text)
    if not keys:
        raise FleetError("no ssh-ed25519 key found")
    if one and len(keys) != 1:
        raise FleetError(f"expected one ssh-ed25519 key, found {len(keys)}")
    return [bech32_encode("age", ed25519_to_x25519(k)) for k in keys]


# ── admins + .sops.yaml ───────────────────────────────────────────────────

ADMINS_HEADER = """\
# Admin age recipients for sops: one `age1…` per line, `#` comments allowed.
# Every nix/secrets/<host>/<group>.yaml is encrypted to all of them plus the host's own key.
# `just secrets-init` adds this machine's key; `just sops-config` re-renders .sops.yaml.
"""

SOPS_HEADER = """\
# .sops.yaml — generated — do not edit.
# Rendered by `just sops-config` (host-add, host-register and secrets-init run it too) from
# nix/hosts/hosts.toml (host age keys) and nix/keys/admins.age (admin recipients): every
# nix/secrets/<host>/<group>.yaml is encrypted to all admins plus that host's own key.
"""


def read_admins(root: Path) -> list[str]:
    path = root / ADMINS
    if not path.exists():
        return []
    keys: list[str] = []
    for n, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if len(line.split()) != 1:
            raise FleetError(f"{ADMINS}:{n}: expected one age recipient per line")
        try:
            check_age_recipient(line)
        except FleetError as e:
            raise FleetError(f"{ADMINS}:{n}: {e}") from None
        if line not in keys:
            keys.append(line)
    return keys


def add_admin(root: Path, key: str, comment: str) -> bool:
    """Append `key` to admins.age; False if it is already listed."""
    check_age_recipient(key)
    if key in read_admins(root):
        return False
    path = root / ADMINS
    text = path.read_text(encoding="utf-8") if path.exists() else ADMINS_HEADER
    if text and not text.endswith("\n"):
        text += "\n"
    comment = " ".join(comment.split())
    text += key + (f"  # {comment}" if comment else "") + "\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    write_atomic(path, text)
    return True


def host_recipients(data: dict, name: str, admins: list[str]) -> list[tuple[str, str]]:
    table = data[name]
    keys = [(k, "admin") for k in admins]
    age = table.get("age")
    if age is not None:
        if not isinstance(age, str):
            raise FleetError(f"{REGISTRY}: [{name}] age must be a string")
        try:
            check_age_recipient(age)
        except FleetError as e:
            raise FleetError(f"{REGISTRY}: [{name}] {e}") from None
        if age not in admins:
            keys.append((age, f"host {name}"))
    return keys


def render_sops(root: Path) -> str:
    _, data = read_registry(root)
    admins = read_admins(root)
    out = [SOPS_HEADER.rstrip("\n")]
    rules = []
    for name, table in data.items():
        if not isinstance(table, dict):
            raise FleetError(f"{REGISTRY}: top-level key '{name}' is not a host table")
        if not matches(NAME_RE, name):
            raise FleetError(f"{REGISTRY}: invalid host name '{name}'")
        rules.append((name, host_recipients(data, name, admins)))
    if not rules:
        out.append("creation_rules: []")
    else:
        out.append("creation_rules:")
        for name, keys in rules:
            out.append(f"  - path_regex: nix/secrets/{name}/[^/]+\\.yaml$")
            out.append("    key_groups:")
            if keys:
                out.append("      - age:")
                out.extend(f"          - {key}  # {label}" for key, label in keys)
            else:
                out.append(f"      - age: []  # no recipients yet: just secrets-init, just host-register {name}")
    return "\n".join(out) + "\n"


# ── secret payloads ───────────────────────────────────────────────────────


def nod_env(extra: dict) -> str:
    """Nod's .env exactly as deployment/self-host/setup.sh writes it (NOD_TAG).

    setup.sh keeps .env.example minus the four keys it generates, then appends
    COMPOSE_PROJECT_NAME (`nod` here, stable instead of nod-<random>),
    NOD_AUTH_TOKEN (`openssl rand -hex 32`), NOD_VAULT_KEY (`openssl rand -base64 32`)
    and NOD_POSTGRES_PASSWORD (`openssl rand -hex 32`). NOD_PUBLIC_URL is left out:
    the nod-up agent writes it to runtime.env from the host's Tailscale name.
    """
    lines = [
        f"# Nod self-host .env in the format of setup.sh ({NOD_TAG}); written by `just nod-secrets`.",
        "# NOD_PUBLIC_URL is not set here: nod-up writes it to runtime.env at runtime.",
        "PORT=4310",
        "NOD_BIND_ADDRESS=127.0.0.1",
        "NOD_ANALYTICS_ENABLED=false",
        "NOD_SERVER_MEMORY=2g",
        "NOD_BROWSER_MEMORY=3g",
        "NOD_WORKSPACE_MEMORY=2g",
        "COMPOSE_PROJECT_NAME=nod",
        "NOD_AUTH_TOKEN=" + secrets.token_hex(32),
        "NOD_VAULT_KEY=" + base64.b64encode(secrets.token_bytes(32)).decode("ascii"),
        "NOD_POSTGRES_PASSWORD=" + secrets.token_hex(32),
    ]
    token = extra.get("TELEGRAM_BOT_TOKEN", "")
    user = extra.get("TELEGRAM_ALLOWED_USER_ID", "")
    if token or user:
        # Nod's smallest Telegram setup (docs: deploy/configuration.md#channels): polling.
        if not (token and user):
            raise FleetError("Telegram needs both TELEGRAM_BOT_TOKEN and TELEGRAM_ALLOWED_USER_ID")
        if not re.fullmatch(r"[0-9]+:[A-Za-z0-9_-]+", token):
            raise FleetError("TELEGRAM_BOT_TOKEN must look like 123456789:AA… (from @BotFather)")
        if not re.fullmatch(r"[0-9]+", user):
            raise FleetError("TELEGRAM_ALLOWED_USER_ID must be the numeric Telegram user ID")
        lines += [f"TELEGRAM_BOT_TOKEN={token}", f"TELEGRAM_ALLOWED_USER_ID={user}"]
    return "\n".join(lines) + "\n"


def read_extra_env(stream) -> dict:
    allowed = ("TELEGRAM_BOT_TOKEN", "TELEGRAM_ALLOWED_USER_ID")
    extra = {}
    for line in stream.read().splitlines():
        line = line.strip()
        if not line:
            continue
        key, sep, value = line.partition("=")
        if not sep or key not in allowed:
            raise FleetError(f"unexpected input line (allowed: {', '.join(allowed)})")
        if value:
            extra[key] = value
    return extra


def secret_json(key: str, value: str, prefix: str) -> str:
    if value.endswith("\n"):
        value = value[:-1]
    if value.endswith("\r"):
        value = value[:-1]
    if not value:
        raise FleetError("empty input")
    if "\n" in value or "\r" in value:
        raise FleetError("expected a single line")
    if prefix and not value.startswith(prefix):
        raise FleetError(f"expected a value starting with {prefix}")
    return json.dumps({key: value})


# ── ssh config snippet ────────────────────────────────────────────────────


def ssh_config(root: Path, identity: str) -> str:
    _, data = read_registry(root)
    hosts = [normalized(n, t) for n, t in data.items() if isinstance(t, dict)]
    servers = [h for h in hosts if h["role"] == "server" and not h["vm"]]
    if not servers:
        servers = [{"name": "<host>", "sshHost": "<host>", "user": "<user>"}]
    out = []
    for h in servers:
        patterns = h["name"] if h["sshHost"] == h["name"] else f"{h['name']} {h['sshHost']}"
        out.append(f"Host {patterns}")
        if h["sshHost"] != h["name"]:
            out.append(f"  HostName {h['sshHost']}")
        out += [
            f"  User {h['user']}",
            f"  IdentityFile {identity}",
            "  IdentitiesOnly yes",
            "  AddKeysToAgent yes",
            "",
        ]
    return "\n".join(out)


# ── CLI ───────────────────────────────────────────────────────────────────


def print_value(value) -> None:
    if isinstance(value, bool):
        print("true" if value else "false")
    elif isinstance(value, list):
        print(" ".join(str(v) for v in value))
    elif value is not None:
        print(value)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(prog="fleet_registry.py", description=__doc__.split("\n\n")[0])
    default_root = os.environ.get("FLEET_ROOT") or str(Path(__file__).resolve().parent.parent)
    parser.add_argument("--root", default=default_root, help="checkout to operate on (default: $FLEET_ROOT or this repo)")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("add", help="append a host table to the registry")
    p.add_argument("name")
    p.add_argument("role")
    p.add_argument("user")
    p.add_argument("--features", default="")
    p.add_argument("--computer-name", default="")
    p.add_argument("--ssh-host", default="")

    p = sub.add_parser(
        "exists",
        help="exit 0 if the host is in the registry, 1 if not, 3 if it cannot tell (TOML beyond the subset "
        "without tomllib, invalid TOML, a parser limit)",
    )
    p.add_argument("host")

    p = sub.add_parser("get", help="print a normalised registry value")
    p.add_argument("host")
    p.add_argument("key")

    p = sub.add_parser("hosts", help="list host names")
    p.add_argument("--role", choices=ROLES)
    p.add_argument("--no-vm", action="store_true")

    p = sub.add_parser("set-age", help="write or replace a host's age key")
    p.add_argument("host")
    p.add_argument("key")

    p = sub.add_parser("check-age", help="exit 0 if the argument is a valid age recipient")
    p.add_argument("key")

    p = sub.add_parser("age-from-ssh", help="age recipients of the ssh-ed25519 keys in FILE (- = stdin)")
    p.add_argument("file", nargs="?", default="-")
    p.add_argument("--one", action="store_true", help="require exactly one key")

    p = sub.add_parser("render-sops", help="render .sops.yaml")
    p.add_argument("--check", action="store_true", help="exit 1 if .sops.yaml is out of date")
    p.add_argument("--stdout", action="store_true", help="print instead of writing")
    p.add_argument("--quiet", action="store_true")

    p = sub.add_parser("recipients", help="age recipients of a host's secrets (exit 1 if none)")
    p.add_argument("host")

    sub.add_parser("admins", help="list admin recipients")

    p = sub.add_parser("add-admin", help="append an admin recipient to nix/keys/admins.age")
    p.add_argument("key")
    p.add_argument("--comment", default="")

    p = sub.add_parser("nod-env", help="generate Nod's .env (setup.sh format)")
    p.add_argument("--extra-stdin", action="store_true", help="read TELEGRAM_*=… lines from stdin")
    p.add_argument("--json", action="store_true", help='print {"env": "<.env>"} for sops')

    p = sub.add_parser("secret-json", help='read one line from stdin, print {"KEY": "<line>"}')
    p.add_argument("key")
    p.add_argument("--require-prefix", default="")

    p = sub.add_parser("ssh-config", help="~/.ssh/config snippet for the servers")
    p.add_argument("identity")

    args = parser.parse_args(argv)
    root = Path(args.root)

    if args.cmd == "add":
        warnings = add_host(
            root, args.name, args.role, args.user, split_features(args.features), args.computer_name, args.ssh_host
        )
        print(f"Added [{args.name}] to {REGISTRY}")
        for w in warnings:
            print(f"WARNING: {w}", file=sys.stderr)
    elif args.cmd == "exists":
        if not registry_has(root, args.host):
            raise FleetError(f"unknown host '{args.host}' — not in {REGISTRY} (add it with `just host-add`)")
    elif args.cmd == "get":
        _, data = read_registry(root)
        entry = normalized(args.host, host_table(data, args.host))
        if args.key not in entry:
            raise FleetError(f"unknown key '{args.key}' (one of: {', '.join(entry)})")
        print_value(entry[args.key])
    elif args.cmd == "hosts":
        _, data = read_registry(root)
        for name, table in data.items():
            if not isinstance(table, dict):
                continue
            entry = normalized(name, table)
            if (args.role and entry["role"] != args.role) or (args.no_vm and entry["vm"]):
                continue
            print(name)
    elif args.cmd == "set-age":
        set_age(root, args.host, args.key)
        print(f"[{args.host}] age = \"{args.key}\" in {REGISTRY}")
    elif args.cmd == "check-age":
        check_age_recipient(args.key)
    elif args.cmd == "age-from-ssh":
        if args.file == "-":
            text = sys.stdin.read()
        else:
            try:
                text = Path(args.file).read_text(encoding="utf-8")
            except OSError as e:
                raise FleetError(f"{args.file}: {e.strerror}") from None
        for recipient in age_from_ssh(text, args.one):
            print(recipient)
    elif args.cmd == "render-sops":
        rendered = render_sops(root)
        path = root / SOPS_CONFIG
        current = path.read_text(encoding="utf-8") if path.exists() else None
        if args.stdout:
            sys.stdout.write(rendered)
        elif args.check:
            if current != rendered:
                raise FleetError(f"{SOPS_CONFIG} is out of date — run `just sops-config`")
        elif current == rendered:
            if not args.quiet:
                print(f"{SOPS_CONFIG} unchanged")
        else:
            write_atomic(path, rendered)
            print(f"Updated {SOPS_CONFIG}")
    elif args.cmd == "recipients":
        _, data = read_registry(root)
        host_table(data, args.host)
        keys = host_recipients(data, args.host, read_admins(root))
        if not keys:
            raise FleetError(
                f"no age recipient for {args.host} yet — run `just secrets-init` (admin key) "
                f"and/or `just host-register {args.host}`"
            )
        for key, _ in keys:
            print(key)
    elif args.cmd == "admins":
        for key in read_admins(root):
            print(key)
    elif args.cmd == "add-admin":
        if add_admin(root, args.key, args.comment):
            print(f"Added {args.key} to {ADMINS}")
        else:
            print(f"{args.key} is already in {ADMINS}")
    elif args.cmd == "nod-env":
        env = nod_env(read_extra_env(sys.stdin) if args.extra_stdin else {})
        sys.stdout.write(json.dumps({"env": env}) + "\n" if args.json else env)
    elif args.cmd == "secret-json":
        print(secret_json(args.key, sys.stdin.read(), args.require_prefix))
    elif args.cmd == "ssh-config":
        sys.stdout.write(ssh_config(root, args.identity))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except RegistryUnreadable as err:
        print(f"ERROR: {err}", file=sys.stderr)
        sys.exit(3)
    except FleetError as err:
        print(f"ERROR: {err}", file=sys.stderr)
        sys.exit(1)
    except BrokenPipeError:
        sys.exit(1)
