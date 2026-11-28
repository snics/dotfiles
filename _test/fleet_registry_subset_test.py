"""The registry's subset reader (fleet_registry._SubsetReader) against tomllib.

Run by _test/fleet-test.sh with a Python that has tomllib:  python3 _test/fleet_registry_subset_test.py
For every document the subset reader either refuses (RegistryUnreadable) or returns exactly the
table names tomllib finds — it never returns a name tomllib would not, nor misses one. The
documents marked "read" must not be refused (the registry's own shapes); those marked "refuse"
must be (where a header-by-pattern reader would have guessed wrong).
"""

import random
import sys
import tomllib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "_install"))
import fleet_registry as fr  # noqa: E402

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
]


def tomllib_names(text):
    try:
        return [k for k, v in tomllib.loads(text).items() if isinstance(v, dict)]
    except tomllib.TOMLDecodeError:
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
ALPHABET = list('[]"\'=#,.{}\\\n\r\t ') + ["u0041", "\"\"\"", "'''", "[[", "a", "1", "-", "_", "\x01", "é"]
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
sys.exit(1 if failed else 0)
