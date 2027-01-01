#!/usr/bin/env python3
"""Validate the repo's JSON files. Zed and Cursor read JSONC (comments, trailing commas), so
files below zed/ and cursor/ are checked as JSONC; everything else must be strict JSON.

Usage: python3 _test/validate-json.py   (from the repo root; exit 1 when a file is invalid)
"""
import json
import pathlib
import subprocess
import sys

JSONC_DIRS = ("zed/", "cursor/")


def strip_jsonc(text: str) -> str:
    """Drop // and /* */ comments and trailing commas outside strings."""
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
        elif c == '"':
            in_str = True
            out.append(c)
            i += 1
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end < 0:
                raise ValueError("unterminated /* comment")
            i = end + 2
        else:
            out.append(c)
            i += 1
    # Trailing commas: a comma followed only by whitespace before } or ] (strings are intact,
    # so scan again with string tracking).
    s = "".join(out)
    res = []
    in_str = False
    i = 0
    while i < len(s):
        c = s[i]
        if in_str:
            res.append(c)
            if c == "\\" and i + 1 < len(s):
                res.append(s[i + 1])
                i += 2
                continue
            if c == '"':
                in_str = False
        elif c == '"':
            in_str = True
            res.append(c)
        elif c == ",":
            j = i + 1
            while j < len(s) and s[j] in " \t\r\n":
                j += 1
            if j < len(s) and s[j] in "}]":
                i += 1
                continue
            res.append(c)
        else:
            res.append(c)
        i += 1
    return "".join(res)


def main() -> int:
    files = subprocess.run(
        ["git", "ls-files", "-z", "*.json"], check=True, capture_output=True, text=True
    ).stdout.split("\0")
    errors = 0
    for name in filter(None, files):
        path = pathlib.Path(name)
        jsonc = name.startswith(JSONC_DIRS)
        try:
            text = path.read_text(encoding="utf-8")
            json.loads(strip_jsonc(text) if jsonc else text)
        except (ValueError, UnicodeDecodeError) as exc:
            print(f"  FAIL: {name}{' (JSONC)' if jsonc else ''}: {exc}")
            errors += 1
        else:
            print(f"  OK:   {name}{' (JSONC)' if jsonc else ''}")
    if errors:
        print(f"{errors} JSON file(s) invalid")
        return 1
    print("All JSON files valid.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
