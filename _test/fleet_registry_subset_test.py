"""The registry's subset reader (fleet_registry._SubsetReader) against tomllib.

Run by _test/fleet-test.sh with a Python that has tomllib:  python3 _test/fleet_registry_subset_test.py
For every document the subset reader either refuses (RegistryUnreadable) or returns exactly the
table names tomllib finds — it never returns a name tomllib would not, nor misses one. The
documents marked "read" must not be refused (the registry's own shapes); those marked "refuse"
must be (where a header-by-pattern reader would have guessed wrong). Then `exists` itself, on
registry files: exit 1 ("absent") only after the whole file was read — a lone CR, invalid UTF-8,
nesting or integers past a parser's limits are 3 ("cannot tell"), with tomllib and without.
"""

import os
import random
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "_install"))
import fleet_registry as fr  # noqa: E402

HELPER = Path(__file__).resolve().parent.parent / "_install" / "fleet_registry.py"

REGISTRY = (Path(__file__).resolve().parent.parent / "nix/hosts/hosts.toml").read_text(encoding="utf-8")

CASES = [
    ("read", "the registry itself", REGISTRY),
    ("read", "quoted and literal names, comments", '["quoted-mini"]\nrole = "server"\n\n[ \'single-mini\' ]  # c\nrole = "server"\n'),
    ("read", "an escaped name", '["pi\\u006bachu"]\nrole = "workstation"\n'),
    ("read", "an escaped name (\\U)", '["lab-\\U0000006Dini"]\nrole = "server"\n'),
    ("read", "escapes in values", '[a]\nx = "tab\\t quote\\" slash\\\\ \\u00e9"\ny = \'C:\\path\'\n'),
    ("read", "an array across lines with comments", '[a]\nfeatures = [\n  "k8s", # c\n  # [not-a-host]\n  "media",\n]\n'),
    ("read", "nested arrays, booleans, integers", '[a]\nx = [[1, 2], ["a"], []]\nvm = true\nn = -12_000\nz = 0\n'),
    ("read", "CRLF line endings", '[a]\r\nrole = "server"\r\n# c\r\n[b]\r\n'),
    ("read", "a top-level key", 'version = 1\n[a]\n'),
    ("read", "no trailing newline", '[a]\nrole = "x"'),
    ("read", "empty", ""),
    ("refuse", "a header inside a multi-line string", '[a]\nloginwindowText = """\n[evil]\n"""\n'),
    ("refuse", "a literal multi-line string", "[a]\nx = '''\n[evil]\n'''\n"),
    ("refuse", "a dotted header", "[a.b]\nx = 1\n"),
    ("refuse", "a dotted key", "[a]\nb.c = 1\n"),
    ("refuse", "an array of tables", "[[a]]\nx = 1\n"),
    ("refuse", "an inline table", "[a]\nx = { y = 1 }\n"),
    ("refuse", "a float", "[a]\nx = 3.14\n"),
    ("refuse", "a date", "[a]\nx = 1979-05-27\n"),
    ("refuse", "a hex integer", "[a]\nx = 0x1f\n"),
    ("refuse", "a leading zero", "[a]\nx = 01\n"),
    ("refuse", "an escape outside TOML 1.0", '["a\\x41"]\n'),
    ("refuse", "a surrogate escape", '["\\ud800"]\n'),
    ("refuse", "an unterminated string", '[a]\nx = "open\n'),
    ("refuse", "an unterminated array", "[a]\nx = [1,\n"),
    ("refuse", "a table twice", "[a]\n[a]\n"),
    ("refuse", "a key twice", "[a]\nx = 1\nx = 2\n"),
    ("refuse", "a table named like a top-level key", "a = 1\n[a]\n"),
    ("refuse", "text after a header", "[a] x\n"),
    ("refuse", "a bare word", "[a]\nnonsense\n"),
    ("refuse", "a lone CR", "[a]\rx = 1\n"),
    ("refuse", "a control character in a comment", "# a\x01b\n[a]\n"),
    ("refuse", "a missing value", "[a]\nx =\n"),
    ("refuse", "an array without commas", "[a]\nx = [1 2]\n"),
    ("refuse", "a lone CR after a value, then a header", "[a]\nx = 1\r[evil]\n"),
    ("refuse", "a lone CR in a comment, then a header", "# c\r[evil]\n"),
    ("read", "the 64-bit integer extremes", "[a]\nx = 9223372036854775807\ny = -9_223_372_036_854_775_808\n"),
    ("refuse", "an integer beyond 64 bits (tomllib reads it, Nix does not)", "[a]\nx = 9223372036854775808\n"),
    ("refuse", "an integer past tomllib's digit limit", "[a]\nx = " + "1" * 4301 + "\n"),
    ("read", "arrays nested 32 deep", "[a]\nx = " + "[" * 32 + "]" * 32 + "\n"),
    ("refuse", "arrays nested 33 deep (tomllib reads them)", "[a]\nx = " + "[" * 33 + "]" * 33 + "\n"),
    ("refuse", "arrays nested past Python's recursion limit", "[a]\nx = " + "[" * 3000 + "]" * 3000 + "\n"),
]


def tomllib_names(text):
    """None where tomllib rejects the document — invalid TOML, or one of its limits (the integer
    digit limit raises ValueError, deep nesting RecursionError)."""
    try:
        return [k for k, v in tomllib.loads(text).items() if isinstance(v, dict)]
    except (tomllib.TOMLDecodeError, ValueError, RecursionError, MemoryError):
        return None


failed = 0
for expect, label, text in CASES:
    want = tomllib_names(text)
    try:
        got = fr._SubsetReader(text, "hosts.toml").tables()
    except fr.RegistryUnreadable as err:
        got, why = None, str(err)
    else:
        why = ""
    if got is not None and got != want:
        verdict = f"WRONG: subset {got}, tomllib {want}"
    elif expect == "read" and got is None:
        verdict = f"refused what it must read ({why})"
    elif expect == "refuse" and got is not None:
        verdict = f"read what it must refuse: {got}"
    else:
        verdict = ""
    if verdict:
        failed += 1
        print(f"  FAIL  subset reader: {label}: {verdict}")
    else:
        print(f"  OK    subset reader: {label} ({'refused' if got is None else got})")

names = fr._SubsetReader(REGISTRY, "hosts.toml").tables()
for host in ("pikachu", "lab-mini", "lab-workstation"):
    if host not in names:
        failed += 1
        print(f"  FAIL  subset reader: the registry lists {host}")

# Mutations of the documents above (seeded, so every run is the same): whatever the subset reader
# does not refuse, it must read exactly as tomllib does.
rng = random.Random(20261128)
ALPHABET = list('[]"\'=#,.{}\\\n\r\t ') + ["u0041", "\"\"\"", "'''", "[[", "a", "1", "-", "_", "\x01", "é",
                                          "9223372036854775808", "1" * 25, "[" * 31, "\r\n"]
seeds = [text for _, _, text in CASES if text]
wrong = 0
for _ in range(4000):
    doc = list(rng.choice(seeds))
    for _ in range(rng.randint(1, 4)):
        pos = rng.randrange(len(doc) + 1)
        op = rng.random()
        if op < 0.4 or not doc:
            doc[pos:pos] = list(rng.choice(ALPHABET))
        elif op < 0.7:
            del doc[min(pos, len(doc) - 1)]
        else:
            doc[min(pos, len(doc) - 1)] = rng.choice(ALPHABET)
    text = "".join(doc)
    try:
        got = fr._SubsetReader(text, "hosts.toml").tables()
    except fr.RegistryUnreadable:
        continue
    want = tomllib_names(text)
    if got != want:
        wrong += 1
        if wrong <= 5:
            print(f"  FAIL  subset reader (mutation): {text!r}: subset {got}, tomllib {want}")
if wrong:
    failed += 1
else:
    print("  OK    subset reader: 4000 mutations — refused, or read exactly as tomllib reads them")

# `exists` on registry files, as bootstrap.sh and bootstrap-nix.sh run it: with tomllib and with
# tomllib blocked (the subset reader). Never 1 for a registry it could not read whole.
FILE_CASES = [
    # label, the file's bytes, host, exit with tomllib, exit without
    ("a registered host", b'[pikachu]\nrole = "workstation"\n', "pikachu", 0, 0),
    ("an unregistered host", b'[pikachu]\nrole = "workstation"\n', "nope", 1, 1),
    ("CRLF line ends", b'[pikachu]\r\nrole = "workstation"\r\n', "pikachu", 0, 0),
    ("a header behind a lone CR in a comment", b'# note\r[evil-mini]\nrole = "server"\n', "evil-mini", 3, 3),
    ("a header behind a lone CR after a value", b"[a]\nx = 1\r[evil-mini]\n", "evil-mini", 3, 3),
    ("invalid UTF-8", b'[pikachu]\nx = "\xff"\n', "pikachu", 3, 3),
    ("arrays nested past the parsers' limits", b"[a]\nx = " + b"[" * 3000 + b"]" * 3000 + b"\n", "nope", 3, 3),
    ("an integer past tomllib's digit limit", b"[a]\nx = " + b"1" * 5000 + b"\n", "nope", 3, 3),
    ("an integer beyond 64 bits", b"[a]\nx = 9223372036854775808\n", "nope", 1, 3),
]
with tempfile.TemporaryDirectory() as tmp:
    root, block = Path(tmp, "root"), Path(tmp, "notoml")
    (root / "nix/hosts").mkdir(parents=True)
    block.mkdir()
    (block / "tomllib.py").write_text('raise ImportError("tomllib blocked by fleet_registry_subset_test")\n')
    plain_env = {k: v for k, v in os.environ.items() if k != "PYTHONPATH"}
    for label, doc, host, want_toml, want_subset in FILE_CASES:
        (root / "nix/hosts/hosts.toml").write_bytes(doc)
        for how, env, want in (
            ("tomllib", plain_env, want_toml),
            ("subset", dict(plain_env, PYTHONPATH=str(block)), want_subset),
        ):
            rc = subprocess.run(
                [sys.executable, str(HELPER), "--root", str(root), "exists", host],
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            ).returncode
            if rc != want:
                failed += 1
                print(f"  FAIL  exists ({how}): {label}: exit {rc}, expected {want}")
            else:
                print(f"  OK    exists ({how}): {label} → {rc}")
    (root / "nix/hosts/hosts.toml").write_bytes(b"[a]\r\nx = 1\r\n# c\rd\n")
    if "\r" in fr.read_registry_text(root).replace("\r\n", ""):
        print("  OK    read_registry_text keeps a lone CR (no newline translation)")
    else:
        failed += 1
        print("  FAIL  read_registry_text keeps a lone CR (no newline translation)")
sys.exit(1 if failed else 0)
