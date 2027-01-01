"""Interactive package updates for the dotfiles checkout."""

import argparse
from collections import Counter
from contextlib import ExitStack
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

from common import Candidate, UpdateError, clean, holds, read_rules, run
from nix_update import NixUpdate
from packages import (
    brew_declarations, brew_outdated, cargo_outdated, casks_with_installers, cleanup_brew,
    declared_brew, mas_outdated, refresh_brew, upgrade_brew, upgrade_cargo, upgrade_mas,
)


TARGETS = {
    "brew": ("brew", "Homebrew"),
    "mas": ("mas", "Mac App Store"),
    "asdf": ("asdf", "asdf plugins"),
    "rust": ("rustup", "Rust toolchain"),
    "nvim": ("nvim", "Neovim plugins"),
    "rex": ("rex", "Rex skill, hooks, and configuration"),
    "plugins": ("claude", "Claude Code plugins"),
    "skills": ("npx", "Agent skills"),
    "krew": ("kubectl", "Krew plugins"),
    "zsh": ("zimfw", "Zim framework and modules"),
    "nix": ("nix", "nix-darwin"),
    "system": ("softwareupdate", "macOS Software Update"),
}
DATA_ERRORS = (UpdateError, OSError, ValueError, KeyError, TypeError)


class Report:
    def __init__(self):
        self.items = []

    def record(self, status, label, detail=""):
        self.items.append((status, label, detail))

    def fail(self, label, error):
        self.record("failed", label, str(error))

    def summary(self):
        for status, label, detail in self.items:
            print(f"  {status:7} {label}" + (f" ({detail})" if detail else ""))
        counts = Counter(status for status, _, _ in self.items)
        print(", ".join(f"{counts[status]} {status}" for status in ("updated", "skipped", "held", "failed")))
        return int(counts["failed"] > 0)


def rex_status(state, message):
    if shutil.which("rex-status"):
        subprocess.run(["rex-status", state, message], env={**os.environ, "REX_STATUS_APP": "update"})


def show_row(index, row, reasons):
    detail = f"  ({row.note})" if row.note else ""
    if reasons:
        detail += f"  [held] {', '.join(reasons)}"
    return f"{index:3}  {row.source:7} {row.name}  {row.installed} -> {row.available}{detail}"


def choose(rows, defaults):
    if shutil.which("fzf") and os.environ.get("TERM") not in ("dumb", None):
        args = ["fzf", "--multi", "--sync", "--layout=reverse", "--no-sort",
                "--header=Tab toggles a row. Enter reviews the selection. Esc cancels."]
        if defaults:
            preselect = "+".join(f"pos({index})+select" for index in sorted(defaults))
            args.extend(("--bind", f"start:{preselect}+first"))
        # fzf's default Enter picks the focused row when everything is unchecked.
        args.extend(("--bind", 'enter:transform:if [ "$FZF_SELECT_COUNT" -gt 0 ]; then echo accept; else echo abort; fi'))
        entries = {line: index for index, line in enumerate(rows, 1)}
        env = {**os.environ, "FZF_DEFAULT_OPTS": "", "FZF_DEFAULT_OPTS_FILE": "", "SHELL": "/bin/sh"}
        rex_status("blocked", "Select updates")
        response = subprocess.run(args, input="\n".join(rows) + "\n", text=True,
                                  stdout=subprocess.PIPE, env=env)
        if response.returncode in (1, 130):
            return set()
        if response.returncode == 0:
            try:
                return {entries[line] for line in response.stdout.splitlines()}
            except KeyError:
                raise UpdateError("fzf returned an unknown update row") from None
        print(f"fzf exited {response.returncode}. Using numbered selection.", file=sys.stderr)

    for index, line in enumerate(rows, 1):
        print(f"[{'x' if index in defaults else ' '}] {line}")
    while True:
        try:
            reply = input("Enter to keep this selection, numbers to toggle, or 'none' to skip: ").strip()
        except EOFError:
            return set()
        if reply == "none":
            return set()
        words = reply.split()
        if all(re.fullmatch(r"[1-9][0-9]{0,8}", word) and int(word) <= len(rows) for word in words):
            return defaults.symmetric_difference(int(word) for word in words)
        print("Use the numbers shown in the list.")


def confirm(question, automatic, override=False):
    if automatic:
        return not override
    rex_status("blocked", question)
    try:
        return input(f"{question} [y/N] ").strip().lower() in ("y", "yes")
    except EOFError:
        return False
    finally:
        rex_status("working", "Updating")


def plugins(home):
    marketplace_file = home / ".claude/plugins/known_marketplaces.json"
    try:
        entries = json.loads(marketplace_file.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise UpdateError(f"Claude marketplace file missing: {marketplace_file}") from None
    if not isinstance(entries, dict):
        raise UpdateError(f"Invalid Claude marketplace file: {marketplace_file}")
    marketplaces = set()
    for name, metadata in entries.items():
        if metadata["source"]["source"] == "github":
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", name):
                raise UpdateError(f"Invalid Claude marketplace name: {name!r}")
            marketplaces.add(name)
    commands = [("claude", "plugin", "marketplace", "update", "--", name) for name in sorted(marketplaces)]
    errors = run_steps(commands)
    installed = json.loads(run("claude", "plugin", "list", "--json", capture=True))
    for item in installed:
        name = item["id"]
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*@[A-Za-z0-9][A-Za-z0-9_.-]*", name):
            raise UpdateError(f"Invalid Claude plugin ID: {name!r}")
        if name.split("@", 1)[1] in marketplaces:
            errors.extend(run_steps([("claude", "plugin", "update", "--", name)]))
    if errors:
        raise UpdateError(", ".join(errors))
    print("Restart Claude Code to load updated plugins.")


def run_steps(commands):
    errors = []
    for command in commands:
        try:
            run(*command)
        except (UpdateError, OSError) as error:
            errors.append(str(error))
    return errors


def apply_target(key, home, repo):
    if key == "system":
        run("sudo", "softwareupdate", "-i", "-a")
    elif key == "asdf":
        run("asdf", "plugin", "update", "--all")
    elif key == "rust":
        run("rustup", "update")
    elif key == "nvim":
        run("nvim", "--headless", "+Lazy! sync", "+qa")
    elif key == "krew":
        run("kubectl", "krew", "update")
        run("kubectl", "krew", "upgrade")
    elif key == "zsh":
        zimfw = Path(os.environ["ZIM_HOME"]) / "zimfw.zsh"
        for action in ("update", "upgrade"):
            if zimfw.is_file():
                run("zsh", "-f", "-c", 'zstyle ":zim:zmodule" use degit; source "$1" "$2"',
                    "update-zim", zimfw, action)
            else:
                run("zimfw", action)
    elif key == "rex":
        errors = run_steps([("rex", "skill", "setup", "--agent", "claude", "--agent", "codex", "--session-naming"),
                            ("rex", "config", "check")])
        if subprocess.run(["rex", "server", "status"], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode == 0:
            errors.extend(run_steps([("rex", "config", "reload")]))
        if errors:
            raise UpdateError(", ".join(errors))
    elif key == "plugins":
        plugins(home)
    elif key == "skills":
        commands = [("npx", "-y", "skills", "update", "-g", "-y"),
                    ("bash", repo / "_install/legal-skills.sh")]
        if shutil.which("codex"):
            commands.append(("bash", repo / "_install/codex-marketing-skills.sh"))
        if (home / ".t3/userdata/providers/claudeAgent").is_dir():
            commands.append(("bash", repo / "_install/t3.sh"))
        errors = run_steps(commands)
        if errors:
            raise UpdateError(", ".join(errors))
    elif key == "dock":
        run("zsh", "-f", "-e", "-c", 'source "$1"; _mkdock', "update-dock", repo / "zsh/functions/mkdock.zsh")


class Inventory:
    def __init__(self, rebuild, managed_brew, report, list_only=False):
        self.home = Path.home()
        self.repo = self.home / ".dotfiles"
        self.rebuild = rebuild
        self.managed_brew = managed_brew
        self.report = report
        self.list_only = list_only
        self.brew_catalog = {}
        self.nix = None

    def brew_candidates(self):
        declarations = brew_declarations() if self.managed_brew else None
        if declarations is not None:
            print("Newer Homebrew taps on this Mac come from update nix.")
        elif not self.list_only:
            try:
                refresh_brew()
            except DATA_ERRORS as error:
                self.report.fail("brew update", error)
        for source in ("brew", "cask"):
            try:
                rows = brew_outdated(source)
                self.brew_catalog[source] = rows
                if declarations is not None:
                    rows = declared_brew(rows, declarations[source])
                if source == "cask":
                    rows = casks_with_installers([row for row in rows if row.available != "latest"])
                yield from rows
            except DATA_ERRORS as error:
                self.report.fail(source, error)

    def discover(self, targets, explicit, stack):
        for target in targets:
            tool, name = TARGETS[target]
            try:
                if target == "nix":
                    nix = shutil.which("nix") or shutil.which("/run/current-system/sw/bin/nix")
                    if nix and shutil.which(self.rebuild):
                        self.nix = NixUpdate(nix, self.rebuild, self.home)
                        yield from self.nix.preview(stack)
                        continue
                elif target == "zsh" and (Path(os.environ["ZIM_HOME"]) / "zimfw.zsh").is_file():
                    yield Candidate("target", target, name)
                    continue
                else:
                    has_tool = shutil.which(tool)
                    if target == "rust" and shutil.which("cargo"):
                        if has_tool:
                            yield Candidate("target", target, name)
                        yield from cargo_outdated(self.repo, self.report.fail)
                        continue
                    if has_tool and target == "krew":
                        has_tool = subprocess.run(
                            ["kubectl", "krew", "version"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                        ).returncode == 0
                    if has_tool:
                        if target == "brew":
                            yield from self.brew_candidates()
                        elif target == "mas":
                            yield from mas_outdated()
                        else:
                            yield Candidate("target", target, name)
                        continue
                if explicit:
                    self.report.record("skipped", target, "not installed")
            except DATA_ERRORS as error:
                self.report.fail(target, error)

    def apply(self, choices, rules, automatic):
        permitted = {(row.source, row.key.rsplit("/", 1)[-1]) for row in choices}
        protected = {
            row.key.rsplit("/", 1)[-1] for kind in self.brew_catalog for row in self.brew_catalog[kind]
            if (row.source, row.key.rsplit("/", 1)[-1]) not in permitted
        }
        inputs = []
        last = []
        brewed = False
        for row in choices:
            if row.source == "input":
                inputs.append(row)
            elif row.key in ("dock", "system") and row.source == "target":
                last.append(row)
            else:
                upgraded = self.apply_one(row, protected)
                brewed = brewed or (upgraded and row.source in ("brew", "cask"))
        if brewed:
            try:
                cleanup_brew()
            except DATA_ERRORS as error:
                self.report.fail("brew cleanup", error)
        if inputs:
            self.nix.apply(
                inputs, [rule for rule in rules if rule.source in ("nix", "any")],
                lambda question, override=False: confirm(question, automatic, override), self.report.record,
            )
        for row in last:
            self.apply_one(row, protected)

    def apply_one(self, row, protected):
        print(f"Updating {row.label}…")
        try:
            if row.source in ("brew", "cask"):
                if not upgrade_brew(row, protected, "brew" in self.brew_catalog):
                    self.report.record("skipped", row.label, f"Already at {row.available}")
                    return False
            elif row.source == "mas":
                upgrade_mas(row)
            elif row.source == "cargo":
                upgrade_cargo(row, self.repo)
            else:
                apply_target(row.key, self.home, self.repo)
        except DATA_ERRORS as error:
            self.report.fail(row.label, error)
            return False
        self.report.record("updated", row.label)
        return True


def main():
    if sys.version_info < (3, 9):
        print("update requires Python 3.9 or later.", file=sys.stderr)
        return 1
    rebuild, managed, *arguments = sys.argv[1:]
    parser = argparse.ArgumentParser(prog="update", add_help=False, allow_abbrev=False)
    parser.add_argument("-y", "--all", action="store_true")
    parser.add_argument("-d", "--dock", action="store_true")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("targets", nargs="*")
    args = parser.parse_intermixed_args(arguments)

    report = Report()
    inventory = Inventory(rebuild, managed == "yes", report, args.list)
    try:
        rules = read_rules(inventory.repo / "update-rules.conf")
    except DATA_ERRORS as error:
        print(f"Cannot read the update rules. {error}", file=sys.stderr)
        return 1
    targets = []
    for name in dict.fromkeys(args.targets or TARGETS):
        if name not in TARGETS:
            report.fail(f"Unknown target {clean(name)!r}", "See update help")
        else:
            targets.append(name)
    interactive = not args.list and not args.all
    if interactive and (targets or args.dock) and not (sys.stdin.isatty() and sys.stdout.isatty()):
        print("Interactive update needs a terminal. Use update --list or update -y.", file=sys.stderr)
        return 1

    try:
        if not args.list:
            rex_status("working", "Checking for updates")
        with ExitStack() as stack:
            rows = list(inventory.discover(targets, bool(args.targets), stack))
            if args.dock:
                rows.append(Candidate("target", "dock", "Dock rebuild"))
            reasons = [[*holds(row, rules), *([row.unavailable] if row.unavailable else [])] for row in rows]
            defaults = {index for index, why in enumerate(reasons, 1) if not why}
            lines = [show_row(index, row, why) for index, (row, why) in enumerate(zip(rows, reasons), 1)]
            if any(row.source == "input" for row in rows):
                print("Nix package changes and package holds are checked after building the selected inputs.")
            if interactive and rows:
                chosen = choose(lines, defaults)
            else:
                for line in lines:
                    print(line)
                chosen = defaults

            if not args.list:
                count = sum(index in chosen and not row.unavailable for index, row in enumerate(rows, 1))
                if count and not confirm(f"Install {count} selected update(s)?", args.all):
                    chosen = set()
                choices = []
                for index, (row, why) in enumerate(zip(rows, reasons), 1):
                    if index in chosen and not row.unavailable:
                        choices.append(row)
                    elif why:
                        report.record("held", row.label, ", ".join(why))
                    else:
                        report.record("skipped", row.label)
                inventory.apply(choices, rules, args.all)
            elif not rows and not report.items:
                print("No update candidates.")
    except KeyboardInterrupt:
        print("\nUpdate interrupted.", file=sys.stderr)
        report.summary()
        if not args.list:
            rex_status("error", "Update interrupted")
        return 130
    except DATA_ERRORS as error:
        report.fail("update", error)

    if args.list and not report.items:
        return 0
    status = report.summary()
    if not args.list:
        rex_status("error" if status else "done", "Update failed" if status else "Update finished")
    return status


if __name__ == "__main__":
    sys.exit(main())
